# =============================================================================
# Raccourcis du lab — à lancer depuis le VPS, à la racine du dépôt
# =============================================================================
ADMIN   := vm-admin
# Exécute une commande dans vm-admin en tant qu'utilisateur ubuntu, dans ~/ansible
IN_ADMIN := lxc exec $(ADMIN) --user 1000 --group 1000 --env HOME=/home/ubuntu --cwd /home/ubuntu/ansible --

.DEFAULT_GOAL := help
.PHONY: help up sync ping adhoc check setup setup-dry verify-setup sysinfo cibles verify-cibles users verify-users nginx verify-nginx report shell status down

help: ## Affiche cette aide
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

up: ## Crée et configure les 3 machines du lab
	@bash scripts/setup-lab.sh

sync: ## Recopie le dossier ansible/ dans vm-admin (conserve les clés de keys/)
	lxc exec $(ADMIN) -- bash -c 'rm -rf /tmp/keys.bak; [ -d /home/ubuntu/ansible/keys ] && mv /home/ubuntu/ansible/keys /tmp/keys.bak; rm -rf /home/ubuntu/ansible'
	lxc file push -r ansible $(ADMIN)/home/ubuntu/
	lxc exec $(ADMIN) -- bash -c 'if [ -d /tmp/keys.bak ]; then rm -rf /home/ubuntu/ansible/keys && mv /tmp/keys.bak /home/ubuntu/ansible/keys; fi'
	lxc exec $(ADMIN) -- chown -R ubuntu:ubuntu /home/ubuntu/ansible
	lxc exec $(ADMIN) -- chmod -R go-w /home/ubuntu/ansible

ping: ## Vérifie la connectivité Ansible vers les 3 hôtes
	$(IN_ADMIN) ansible all -m ping

adhoc: ## Lance toutes les commandes ad hoc du TP
	$(IN_ADMIN) bash adhoc.sh

check: ## Lance le playbook de vérification + génère le rapport
	$(IN_ADMIN) ansible-playbook playbooks/check.yml

setup: ## Exécute playbook_setup.yml (dossier, demo.txt, htop)
	$(IN_ADMIN) ansible-playbook playbooks/playbook_setup.yml

setup-dry: ## Simule playbook_setup.yml sans rien modifier (--check --diff)
	$(IN_ADMIN) ansible-playbook playbooks/playbook_setup.yml --check --diff

verify-setup: ## Vérifie le résultat de playbook_setup.yml par des commandes ad hoc
	$(IN_ADMIN) ansible targets -b -a "ls -l /opt/startup"
	$(IN_ADMIN) ansible targets -b -a "cat /opt/startup/demo.txt"
	$(IN_ADMIN) ansible targets -a "htop --version"

sysinfo: ## Exécute playbook_sysinfo.yml et rapatrie docs/sysinfo.txt
	$(IN_ADMIN) ansible-playbook playbooks/playbook_sysinfo.yml
	lxc file pull $(ADMIN)/home/ubuntu/ansible/reports/sysinfo.txt docs/sysinfo.txt
	@echo "Fichier disponible : docs/sysinfo.txt"

cibles: ## Exécute playbook_cibles.yml (nginx / backup / debug selon la machine)
	$(IN_ADMIN) ansible-playbook playbooks/playbook_cibles.yml

verify-cibles: ## Vérifie que chaque action n'a touché que sa machine
	$(IN_ADMIN) ansible all -m shell -a "dpkg -s nginx >/dev/null 2>&1 && echo 'nginx : installé' || echo 'nginx : absent'"
	$(IN_ADMIN) ansible all -a "getent passwd backup"
	$(IN_ADMIN) curl -sI http://vm-applications | head -n1

users: ## Exécute playbook_users.yml (deploy / monitoring / backup + clés SSH)
	$(IN_ADMIN) ansible-playbook playbooks/playbook_users.yml

verify-users: ## Teste la connexion SSH de chaque utilisateur avec sa propre clé
	$(IN_ADMIN) ssh -i keys/deploy -o StrictHostKeyChecking=accept-new deploy@vm-applications 'echo "$$(whoami)@$$(hostname) groupe=$$(id -gn)"'
	$(IN_ADMIN) ssh -i keys/monitoring -o StrictHostKeyChecking=accept-new monitoring@localhost 'echo "$$(whoami)@$$(hostname) groupe=$$(id -gn)"'
	$(IN_ADMIN) ssh -i keys/backup -o StrictHostKeyChecking=accept-new backup@vm-databases 'echo "$$(whoami)@$$(hostname) groupe=$$(id -gn)"'

nginx: ## Exécute playbook_nginx.yml (nginx + page d'accueil dynamique)
	$(IN_ADMIN) ansible-playbook playbooks/playbook_nginx.yml

verify-nginx: ## Vérifie la page d'accueil, la sauvegarde .bak et l'heure du dernier redémarrage
	$(IN_ADMIN) ansible applications -b -a "ls -l /var/www/html"
	$(IN_ADMIN) ansible applications -b -a "systemctl show nginx -p ActiveEnterTimestamp"
	$(IN_ADMIN) curl -s http://vm-applications/ | grep -E "<h1>|class=\"env\""

report: check ## Rapatrie le rapport généré dans docs/
	lxc file pull $(ADMIN)/home/ubuntu/ansible/reports/comparaison.md docs/comparaison.md
	@echo "Rapport disponible : docs/comparaison.md"

shell: ## Ouvre un shell dans vm-admin (utilisateur ubuntu)
	lxc exec $(ADMIN) -- sudo -iu ubuntu

status: ## Affiche l'état des machines et leurs limites
	@lxc list -c ns4
	@for vm in vm-admin vm-applications vm-databases; do \
	  printf "%-16s cpu=%s mem=%s\n" $$vm "$$(lxc config get $$vm limits.cpu)" "$$(lxc config get $$vm limits.memory)"; \
	done

down: ## Supprime les machines du lab
	@bash scripts/teardown.sh
