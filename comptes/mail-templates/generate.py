#!/usr/bin/env python3
"""Copie des modèles de mail d'authentik pour l'aperçu du panel de comptes.

Une ConfigMap ne se monte pas d'un namespace à l'autre : on recopie les modèles de
authentik/email-templates.yaml (ConfigMap authentik-email-templates, celle qu'authentik utilise
vraiment) dans comptes/mail-templates.yaml (namespace comptes), montée en lecture seule dans le pod
web. Jamais éditée à la main : relancer ce script après toute modification des modèles. La CI
(`--check`) échoue si la copie diffère de l'original : l'aperçu ne peut pas vieillir.
"""

from __future__ import annotations

import argparse
import pathlib
import sys

import yaml

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "authentik" / "email-templates.yaml"
OUT = ROOT / "comptes" / "mail-templates.yaml"


class _Literal(str):
    pass


def _literal(dumper: yaml.Dumper, data: _Literal) -> yaml.Node:
    style = "|" if "\n" in data and not any(line != line.rstrip() for line in data.splitlines()) else None
    return dumper.represent_scalar("tag:yaml.org,2002:str", data, style=style)


def build() -> str:
    data = yaml.safe_load(SRC.read_text())["data"]
    yaml.add_representer(_Literal, _literal)
    doc = {"apiVersion": "v1", "kind": "ConfigMap",
           "metadata": {"name": "comptes-mail-templates", "namespace": "comptes"},
           "data": {k: _Literal(v) for k, v in data.items()}}
    head = ("# GÉNÉRÉ par comptes/mail-templates/generate.py depuis authentik/email-templates.yaml : ne pas éditer.\n"
            "# Modèles de mail d'authentik, recopiés pour l'aperçu du panel (page « Modèles de mail »).\n---\n")
    return head + yaml.dump(doc, allow_unicode=True, sort_keys=False, width=1000)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    text = build()
    if ap.parse_args().check:
        if not OUT.exists() or OUT.read_text() != text:
            sys.exit(f"{OUT.relative_to(ROOT)} n'est pas à jour : lancer python3 comptes/mail-templates/generate.py")
        print("copie des modèles à jour")
        return
    OUT.write_text(text)
    print(f"écrit {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
