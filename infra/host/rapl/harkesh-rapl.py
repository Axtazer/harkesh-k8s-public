#!/usr/bin/env python3
"""Watts moyens du processeur (RAPL, package-0) pour le collecteur textfile de node-exporter.

energy_uj est lisible par root seulement (0400) : c'est voulu (attaque PLATYPUS par mesure fine de
la consommation, et harkesh fait tourner du code de joueurs). Ce service root lit le compteur toutes
les 15 s et ne publie QUE la moyenne sur l'intervalle ; node-exporter reste non-root.
Aucune entrée externe : un seul chemin fixe. cf. _docs/hote.md
"""
import os
import time

DOMAIN = "/sys/class/powercap/intel-rapl:0"  # package-0 (contient déjà le domaine core : ne pas additionner)
OUT = "/var/lib/node_exporter/textfile/harkesh_rapl.prom"
STEP = 15.0
TOLERANCE = 3.0  # intervalle mesuré hors [12 s, 18 s] (veille, redémarrage, retard) : rien n'est écrit


def read_int(name: str) -> int:
    with open(os.path.join(DOMAIN, name)) as f:
        return int(f.read().strip())


def write(watts: float) -> None:
    body = (
        "# HELP harkesh_rapl_package_watts Puissance moyenne du processeur (RAPL package-0) sur 15 s.\n"
        "# TYPE harkesh_rapl_package_watts gauge\n"
        f"harkesh_rapl_package_watts {watts:.2f}\n"
        "# HELP harkesh_rapl_last_success_timestamp_seconds Dernière écriture réussie de ce fichier.\n"
        "# TYPE harkesh_rapl_last_success_timestamp_seconds gauge\n"
        f"harkesh_rapl_last_success_timestamp_seconds {time.time():.0f}\n"
    )
    tmp = OUT + ".tmp"
    with open(tmp, "w") as f:
        f.write(body)
    os.chmod(tmp, 0o644)
    os.replace(tmp, OUT)  # atomique : node-exporter ne lit jamais un fichier à moitié écrit


def main() -> None:
    wrap = read_int("max_energy_range_uj") + 1
    prev_e, prev_t = read_int("energy_uj"), time.monotonic()
    while True:
        time.sleep(STEP)
        try:
            e, t = read_int("energy_uj"), time.monotonic()
        except (OSError, ValueError):  # lecture ratée : on repart d'une mesure propre au tour suivant
            prev_t = -1e9
            continue
        dt = t - prev_t
        de = (e - prev_e) % wrap  # passage à zéro du compteur
        prev_e, prev_t = e, t
        if abs(dt - STEP) > TOLERANCE:
            continue
        write(de / 1e6 / dt)


if __name__ == "__main__":
    main()
