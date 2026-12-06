#!/usr/bin/env bash
# =============================================================================
# setup-lab.sh — Provisionne le lab Ansible sur un VPS Ubuntu avec LXD
#
#   vm-admin         1 vCPU / 512 Mo  -> control node (Ansible installé)
#   vm-applications  1 vCPU / 1 Go   -> cible
#   vm-databases     2 vCPU / 2 Go   -> cible
#
# Idempotent : peut être relancé sans casser l'existant.
# =============================================================================
set -euo pipefail

IMAGE="ubuntu:24.04"
ADMIN="vm-admin"
TARGETS=("vm-applications" "vm-databases")
ANSIBLE_USER="ubuntu"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

declare -A CPU=( [vm-admin]=1 [vm-applications]=1 [vm-databases]=2 )
declare -A MEM=( [vm-admin]=512MiB [vm-applications]=1GiB [vm-databases]=2GiB )

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m    ✔ %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m    ⚠ %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m    ✖ %s\033[0m\n' "$*" >&2; exit 1; }

# -----------------------------------------------------------------------------
log "1/7 Vérification des prérequis"
command -v lxc >/dev/null 2>&1 || die "LXD absent. Installe-le : sudo snap install lxd && sudo usermod -aG lxd \$USER && newgrp lxd"
lxc info >/dev/null 2>&1 || die "Impossible de joindre LXD. Es-tu dans le groupe 'lxd' ? (newgrp lxd)"
if ! lxc network show lxdbr0 >/dev/null 2>&1; then
  warn "LXD non initialisé, lancement de 'lxd init --auto'"
  lxd init --auto
fi
ok "LXD opérationnel"

# -----------------------------------------------------------------------------
log "2/7 Création des machines"
for vm in "$ADMIN" "${TARGETS[@]}"; do
  if lxc info "$vm" >/dev/null 2>&1; then
    ok "$vm existe déjà"
  else
    lxc launch "$IMAGE" "$vm" -c limits.cpu="${CPU[$vm]}" -c limits.memory="${MEM[$vm]}"
    ok "$vm créée (${CPU[$vm]} vCPU / ${MEM[$vm]})"
  fi
done

# -----------------------------------------------------------------------------
log "3/7 Attente de cloud-init et du réseau"
for vm in "$ADMIN" "${TARGETS[@]}"; do
  lxc exec "$vm" -- cloud-init status --wait >/dev/null 2>&1 || true
  for _ in $(seq 1 30); do
    ip=$(lxc list "$vm" -c 4 --format csv | awk '{print $1}')
    [[ -n "$ip" ]] && break
    sleep 2
  done
  if [[ -z "${ip:-}" ]]; then
    warn "$vm n'a pas d'IPv4. Conflit probable avec le pare-feu de k3s/Docker :"
    warn "  sudo iptables -I FORWARD -i lxdbr0 -j ACCEPT"
    warn "  sudo iptables -I FORWARD -o lxdbr0 -j ACCEPT"
    die  "Corrige puis relance le script."
  fi
  ok "$vm -> $ip"
done

# -----------------------------------------------------------------------------
log "4/7 Installation d'Ansible sur $ADMIN"
if lxc exec "$ADMIN" -- which ansible >/dev/null 2>&1; then
  ok "Ansible déjà installé"
else
  lxc exec "$ADMIN" -- bash -c "apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ansible >/dev/null"
  ok "Ansible installé"
fi
lxc exec "$ADMIN" -- ansible --version | head -n1
if lxc exec "$ADMIN" -- sudo -u "$ANSIBLE_USER" ansible-galaxy collection list ansible.posix 2>/dev/null | grep -q ansible.posix; then
  ok "Collection ansible.posix présente"
else
  lxc exec "$ADMIN" -- sudo -iu "$ANSIBLE_USER" ansible-galaxy collection install ansible.posix
  ok "Collection ansible.posix installée"
fi

# -----------------------------------------------------------------------------
log "5/7 Résolution des noms dans $ADMIN (/etc/hosts)"
for vm in "${TARGETS[@]}"; do
  ip=$(lxc list "$vm" -c 4 --format csv | awk '{print $1}')
  lxc exec "$ADMIN" -- sed -i "/[[:space:]]$vm\$/d" /etc/hosts
  lxc exec "$ADMIN" -- bash -c "echo '$ip $vm' >> /etc/hosts"
  ok "$vm -> $ip"
done

# -----------------------------------------------------------------------------
log "6/7 Clé SSH : génération et distribution"
KEY="/home/$ANSIBLE_USER/.ssh/id_ed25519"
if ! lxc exec "$ADMIN" -- test -f "$KEY"; then
  lxc exec "$ADMIN" -- sudo -u "$ANSIBLE_USER" ssh-keygen -t ed25519 -N "" -C "ansible@vm-admin" -f "$KEY" -q
  ok "Clé générée"
fi
PUBKEY=$(lxc exec "$ADMIN" -- cat "$KEY.pub")

# SSH actif sur vm-admin aussi (connexion de l'utilisateur monitoring, partie 5)
lxc exec "$ADMIN" -- bash -c "command -v sshd >/dev/null || (apt-get update -qq && apt-get install -y -qq openssh-server >/dev/null); systemctl enable --now ssh >/dev/null 2>&1 || true"

for vm in "${TARGETS[@]}"; do
  lxc exec "$vm" -- bash -c "
    command -v sshd >/dev/null || (apt-get update -qq && apt-get install -y -qq openssh-server >/dev/null)
    install -d -m 700 -o $ANSIBLE_USER -g $ANSIBLE_USER /home/$ANSIBLE_USER/.ssh
    touch /home/$ANSIBLE_USER/.ssh/authorized_keys
    grep -qxF '$PUBKEY' /home/$ANSIBLE_USER/.ssh/authorized_keys || echo '$PUBKEY' >> /home/$ANSIBLE_USER/.ssh/authorized_keys
    chown $ANSIBLE_USER:$ANSIBLE_USER /home/$ANSIBLE_USER/.ssh/authorized_keys
    chmod 600 /home/$ANSIBLE_USER/.ssh/authorized_keys
    systemctl enable --now ssh >/dev/null 2>&1 || true"
  ok "Clé déposée sur $vm"
done

# -----------------------------------------------------------------------------
log "7/7 Copie du projet Ansible dans $ADMIN"
# Les clés générées par playbook_users.yml (keys/) sont conservées
lxc exec "$ADMIN" -- bash -c "rm -rf /tmp/keys.bak; [ -d /home/$ANSIBLE_USER/ansible/keys ] && mv /home/$ANSIBLE_USER/ansible/keys /tmp/keys.bak; rm -rf /home/$ANSIBLE_USER/ansible"
lxc file push -r "$REPO_ROOT/ansible" "$ADMIN/home/$ANSIBLE_USER/"
lxc exec "$ADMIN" -- bash -c "if [ -d /tmp/keys.bak ]; then rm -rf /home/$ANSIBLE_USER/ansible/keys && mv /tmp/keys.bak /home/$ANSIBLE_USER/ansible/keys; fi"
lxc exec "$ADMIN" -- chown -R "$ANSIBLE_USER:$ANSIBLE_USER" "/home/$ANSIBLE_USER/ansible"
lxc exec "$ADMIN" -- chmod -R go-w "/home/$ANSIBLE_USER/ansible"   # Ansible ignore un ansible.cfg dans un dossier world-writable
ok "Projet copié dans /home/$ANSIBLE_USER/ansible"

log "Lab prêt 🎉"
lxc list -c ns4
echo
echo "Étape suivante :  make check   (ou : make shell, puis ansible all -m ping)"
