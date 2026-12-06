#!/usr/bin/env bash
# =============================================================================
# adhoc.sh — Commandes ad hoc du TP (à lancer depuis vm-admin, dossier ~/ansible)
#
# Note : -a utilise le module `command`, qui NE passe PAS par un shell.
# Pipes (|), redirections (>) et variables ($VAR) exigent `-m shell`.
# =============================================================================
set -uo pipefail
cd "$(dirname "$0")"

run() { printf '\n\033[1;34m$ %s\033[0m\n' "$*"; "$@"; }

run ansible all -m ping
run ansible all -a "hostname"
run ansible all -a "whoami"
run ansible all -a "uptime"

# Version corrigée de la correction officielle (module shell pour le pipe)
run ansible targets -m shell -a "lscpu | grep '^CPU(s)'"
run ansible targets -m shell -a "free -m | grep Mem"
# nproc respecte la limite CPU du conteneur (lscpu peut afficher celle de l'hôte)
run ansible targets -a "nproc"

# --- Vérification de playbook_setup.yml (après : ansible-playbook playbooks/playbook_setup.yml)
run ansible targets -b -a "ls -l /opt/startup"
run ansible targets -b -a "cat /opt/startup/demo.txt"
run ansible targets -a "htop --version"

# --- Vérification de playbook_cibles.yml (après : ansible-playbook playbooks/playbook_cibles.yml)
run ansible all -m shell -a "dpkg -s nginx >/dev/null 2>&1 && echo 'nginx : installé' || echo 'nginx : absent'"
run ansible all -a "getent passwd backup"

# --- Vérification de playbook_users.yml (après : ansible-playbook playbooks/playbook_users.yml)
run ansible all -m shell -a "for u in deploy monitoring backup; do id \$u 2>/dev/null; done"

# --- Vérification de playbook_nginx.yml (après : ansible-playbook playbooks/playbook_nginx.yml)
run ansible applications -b -a "ls -l /var/www/html"
run curl -s http://vm-applications/
