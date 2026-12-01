#!/usr/bin/env python3
"""Cifra un documento JSON para la pestaña Documentos de la guía.
   GUIDE_PASSWORD=... python3 tools/seal_doc.py origen.json docs/nombre.enc
   El origen en claro NO se sube al repositorio; solo el .enc."""
import os, sys, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fetch_services import seal, unseal
src, out = sys.argv[1], sys.argv[2]
pw = os.environ['GUIDE_PASSWORD']
open(out, 'wb').write(seal(json.load(open(src, encoding='utf-8')), pw))
assert unseal(open(out, 'rb').read(), pw)['title']
print('ok', out)
