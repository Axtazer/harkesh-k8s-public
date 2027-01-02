#!/usr/bin/env python3
"""Santé SMART des disques de harkesh → métriques pour Grafana (cf. _docs/hote.md#santé-des-disques-smart).

Lancé chaque heure par harkesh-smart.timer (root : smartctl lit les disques). Écrit
/var/lib/node_exporter/textfile/harkesh_smart.prom, lu par node-exporter (collecteur textfile).
Lecture seule : aucun test SMART n'est lancé. Un disque en veille n'est pas réveillé (-n standby) :
il garde alors ses dernières valeurs connues, reprises du fichier précédent.

Métriques (étiquette device = /dev/…, model) :
  harkesh_smart_healthy             1 = SMART dit « passed », 0 = échec annoncé par le disque
  harkesh_smart_bad_sectors         SATA : réalloués (5) + en attente (197) + illisibles (198)
  harkesh_smart_load_cycles         SATA : parkings des têtes (193, Load_Cycle_Count), suivi sans alerte
  harkesh_smart_nvme_percentage_used  NVMe : usure annoncée (%)
  harkesh_smart_nvme_media_errors   NVMe : erreurs média
  harkesh_smart_standby             1 = disque en veille à ce passage (valeurs reprises)
  harkesh_smart_readable            0 = disque présent (lsblk) mais SMART illisible (pont USB…) : alerte
  harkesh_smart_last_run_timestamp_seconds
"""
import json
import os
import glob
import re
import subprocess
import time

OUT = "/var/lib/node_exporter/textfile/harkesh_smart.prom"
ATTRS = {5, 197, 198}


def smartctl(*args):
    p = subprocess.run(["smartctl", "--json=c", *args], capture_output=True, text=True, timeout=120)
    return p.returncode, json.loads(p.stdout or "{}")


def esc(v):
    return str(v).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ")


def disks():
    """Disques à lire : ceux que smartctl détecte en ouvrant le périphérique, plus tout disque physique
    vu par le noyau et absent du scan (rien n'est ignoré en silence). Sous Linux, --scan sans « -open »
    annonce tout disque SATA (/dev/sd*) en « -d scsi » : forcé ainsi, smartctl ne parle pas ATA et ne
    rend aucun état SMART. Seul --scan-open détecte « sat » (os_linux.cpp, autodetect_open)."""
    _, scan = smartctl("--scan-open")
    found = {d["name"]: d.get("type", "auto") for d in scan.get("devices", [])}
    for path in sorted(glob.glob("/sys/block/*")):
        name = os.path.basename(path)
        if name.startswith(("loop", "ram", "zram", "dm-", "md", "sr", "nbd")):
            continue
        try:
            if int(open(path + "/size").read().strip() or 0) == 0:
                continue  # lecteur vide (carte SD, USB sans support)
        except (OSError, ValueError):
            pass
        dev = "/dev/" + name
        if name.startswith("nvme"):
            dev = "/dev/" + re.sub(r"n\d+$", "", name)  # nvme0n1 -> nvme0 (contrôleur, comme le scan)
        found.setdefault(dev, "auto")
    return found


def read(name, dtype):
    """smartctl -a, en réessayant en « sat » (SATA, pont USB) si le type détecté ne donne pas SMART."""
    rc, d = smartctl("-a", "-n", "standby", "-d", dtype, name)
    if "smart_status" not in d and rc != 2 and dtype != "sat" and not name.startswith("/dev/nvme"):
        rc2, d2 = smartctl("-a", "-n", "standby", "-d", "sat", name)
        if "smart_status" in d2 or rc2 == 2:
            return rc2, d2
    return rc, d


def previous():
    """Lignes du dernier passage, par disque (pour un disque en veille)."""
    old = {}
    try:
        with open(OUT) as f:
            for line in f:
                m = re.search(r'device="([^"]+)"', line)
                if m and not line.startswith(("#", "harkesh_smart_standby")):
                    old.setdefault(m.group(1), []).append(line.rstrip("\n"))
    except FileNotFoundError:
        pass
    return old


def main():
    old = previous()
    lines = []
    for name, dtype in disks().items():
        rc, d = read(name, dtype)
        if rc == 2 and "standby" in json.dumps(d.get("smartctl", {}).get("messages", [])).lower():
            lines += [l for l in old.get(name, []) if not l.startswith("harkesh_smart_readable")]
            lines.append(f'harkesh_smart_standby{{device="{esc(name)}"}} 1')
            lines.append(f'harkesh_smart_readable{{device="{esc(name)}"}} 1')
            continue
        if "smart_status" not in d:
            # Disque présent mais SMART illisible : le signaler au lieu de l'oublier
            msg = "; ".join(m.get("string", "") for m in d.get("smartctl", {}).get("messages", []))[:200]
            print(f"{name} ({dtype}) : SMART illisible, code {rc} : {msg}")
            lines.append(f'harkesh_smart_readable{{device="{esc(name)}"}} 0')
            continue
        lab = f'device="{esc(name)}",model="{esc(d.get("model_name", "?"))}"'
        lines.append(f'harkesh_smart_readable{{device="{esc(name)}"}} 1')
        lines.append(f'harkesh_smart_standby{{device="{esc(name)}"}} 0')
        lines.append(f'harkesh_smart_healthy{{{lab}}} {1 if d["smart_status"].get("passed") else 0}')
        table = d.get("ata_smart_attributes", {}).get("table")
        if table is not None:
            bad = sum(a.get("raw", {}).get("value", 0) for a in table if a.get("id") in ATTRS)
            lines.append(f'harkesh_smart_bad_sectors{{{lab}}} {bad}')
            for a in table:
                if a.get("id") == 193:  # parkings des têtes (Seagate ST2000DM008 : 600 000 annoncés)
                    lines.append(f'harkesh_smart_load_cycles{{{lab}}} {a.get("raw", {}).get("value", 0)}')
        nv = d.get("nvme_smart_health_information_log")
        if nv:
            lines.append(f'harkesh_smart_nvme_percentage_used{{{lab}}} {nv.get("percentage_used", 0)}')
            lines.append(f'harkesh_smart_nvme_media_errors{{{lab}}} {nv.get("media_errors", 0)}')
    lines.append(f"harkesh_smart_last_run_timestamp_seconds {int(time.time())}")
    os.makedirs(os.path.dirname(OUT), mode=0o755, exist_ok=True)
    tmp = OUT + ".tmp"
    with open(tmp, "w") as f:
        f.write("\n".join(lines) + "\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, OUT)


if __name__ == "__main__":
    main()
