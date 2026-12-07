#!/usr/bin/env bash
# =============================================================================
# teardown.sh — Supprime les machines du lab (libère la RAM du VPS)
# =============================================================================
set -euo pipefail

VMS=("vm-admin" "vm-applications" "vm-databases")

read -r -p "Supprimer définitivement ${VMS[*]} ? [o/N] " answer
[[ "$answer" =~ ^[oOyY]$ ]] || { echo "Annulé."; exit 0; }

for vm in "${VMS[@]}"; do
  if lxc info "$vm" >/dev/null 2>&1; then
    lxc delete --force "$vm"
    echo "✔ $vm supprimée"
  else
    echo "- $vm absente"
  fi
done
