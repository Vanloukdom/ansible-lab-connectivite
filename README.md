# Lab Ansible : vérification de connectivité multi-serveurs

Lab DevOps reproductible qui simule un environnement de développement de trois serveurs sur **un seul VPS**, grâce à des conteneurs système **LXD**. Une machine d'administration pilote les deux autres avec **Ansible**.

## Sommaire

- [Architecture](#architecture)
- [Structure du dépôt](#structure-du-dépôt)
- [Partie 0 : mise en place du lab](#partie-0--mise-en-place-du-lab)
- [Partie 1 : inventaire, connectivité et commandes ad hoc](#partie-1--inventaire-connectivité-et-commandes-ad-hoc)
- [Partie 2 : playbook de préparation (`playbook_setup.yml`)](#partie-2--playbook-de-préparation-playbook_setupyml)
- [Partie 3 : collecte d'informations (`playbook_sysinfo.yml`)](#partie-3--collecte-dinformations-playbook_sysinfoyml)
- [Partie 4 : actions ciblées par machine (`playbook_cibles.yml`)](#partie-4--actions-ciblées-par-machine-playbook_ciblesyml)
- [Partie 5 : utilisateurs, groupes et clés SSH (`playbook_users.yml`)](#partie-5--utilisateurs-groupes-et-clés-ssh-playbook_usersyml)
- [Partie 6 : nginx et page d'accueil dynamique (`playbook_nginx.yml`)](#partie-6--nginx-et-page-daccueil-dynamique-playbook_nginxyml)
- [Mettre à jour le lab après une modification](#mettre-à-jour-le-lab-après-une-modification)
- [Nettoyage](#nettoyage)
- [Dépannage](#dépannage)
- [Concepts mis en pratique](#concepts-mis-en-pratique)

## Architecture

```
VPS Ubuntu 24.04
└── lxdbr0 (bridge LXD)
    ├── vm-admin         1 vCPU / 512 Mo   → control node (Ansible)
    ├── vm-applications  1 vCPU / 1 Go     → cible
    └── vm-databases     2 vCPU / 2 Go     → cible
              ▲
              └── SSH par clé ed25519 (utilisateur ubuntu)
```

**Pourquoi LXD plutôt que des VMs ?** La plupart des VPS n'offrent pas la virtualisation imbriquée (KVM). Les conteneurs système LXD se comportent comme des machines complètes (systemd, SSH, utilisateurs). Leurs limites CPU/RAM sont aussi visibles depuis l'intérieur, ce qui est indispensable pour l'exercice de comparaison.

## Structure du dépôt

```
.
├── Makefile                         # Raccourcis (make help)
├── scripts/
│   ├── setup-lab.sh                 # Provisionnement complet et idempotent du lab
│   └── teardown.sh                  # Suppression des machines
├── ansible/                         # Copié dans vm-admin:/home/ubuntu/ansible
│   ├── ansible.cfg
│   ├── inventory.ini
│   ├── group_vars/applications.yml  # Partie 6 : nginx_env du groupe applications
│   ├── adhoc.sh                     # Commandes ad hoc du TP
│   ├── playbooks/
│   │   ├── check.yml                # Partie 1 : vérification + rapport comparatif
│   │   ├── playbook_setup.yml       # Partie 2 : dossier, fichier, htop
│   │   ├── playbook_sysinfo.yml     # Partie 3 : facts → sysinfo.txt
│   │   ├── playbook_cibles.yml      # Partie 4 : nginx / backup / debug selon la machine
│   │   ├── playbook_users.yml       # Partie 5 : utilisateurs, groupes, clés SSH
│   │   ├── playbook_nginx.yml       # Partie 6 : nginx + page d'accueil dynamique
│   │   ├── files/demo.txt           # Fichier déployé par playbook_setup.yml
│   │   └── templates/
│   │       ├── sysinfo.txt.j2       # Modèle de sysinfo.txt (partie 3)
│   │       └── index.html.j2        # Modèle de la page d'accueil (partie 6)
│   ├── keys/                        # Clés SSH générées (ignorées par Git)
│   └── reports/                     # Fichiers générés (ignorés par Git)
└── docs/
    └── analyse.md                   # Analyse des différences entre les cibles
```

---

## Partie 0 : mise en place du lab

> Toutes les commandes de cette partie se lancent **sur le VPS**, à la racine du dépôt.

### Étape 0.1 : vérifier les ressources du VPS

```bash
free -h
nproc
```
Il faut environ 4 Go de RAM libre.

### Étape 0.2 : installer les outils

```bash
sudo apt install -y make git
sudo snap install lxd
sudo usermod -aG lxd $USER
newgrp lxd                 # applique le groupe sans se déconnecter
lxd init --auto            # crée le stockage et le bridge lxdbr0
lxc network list           # lxdbr0 doit apparaître
```

### Étape 0.3 : récupérer le dépôt

```bash
git clone https://github.com/<ton-compte>/ansible-lab-connectivite.git
cd ansible-lab-connectivite
```

### Étape 0.4 : créer et configurer les 3 machines

```bash
make up
```
Le script `scripts/setup-lab.sh` fait automatiquement, dans l'ordre :
1. il crée les 3 conteneurs avec leurs limites CPU/RAM ;
2. il attend cloud-init et le réseau ;
3. il installe Ansible sur `vm-admin` ;
4. il déclare les cibles dans `/etc/hosts` de `vm-admin` ;
5. il génère une clé SSH ed25519 dans `vm-admin` et la dépose sur les cibles ;
6. il copie le dossier `ansible/` dans `vm-admin:/home/ubuntu/ansible`.

### Étape 0.5 : vérifier l'état du lab

```bash
make status
```
Résultat attendu : les 3 machines sont `RUNNING`, avec une IPv4 et les limites `cpu=1/1/2`, `mem=512MiB/1GiB/2GiB`.

---

## Partie 1 : inventaire, connectivité et commandes ad hoc

**Énoncé :** vérifier que `vm-admin` peut se connecter à toutes les machines via Ansible, exécuter `hostname`, `whoami` et `uptime`, puis documenter les différences de RAM et de CPU entre `vm-applications` et `vm-databases`.

### Étape 1.1 : entrer dans la machine d'administration

```bash
make shell        # sur le VPS
cd ~/ansible      # dans vm-admin
```

### Étape 1.2 : tester SSH à la main

```bash
ssh -o StrictHostKeyChecking=accept-new ubuntu@vm-applications hostname
ssh -o StrictHostKeyChecking=accept-new ubuntu@vm-databases hostname
```
Chaque commande doit afficher le nom de la machine. On valide toujours SSH avant Ansible.

### Étape 1.3 : vérifier l'inventaire

Le fichier `inventory.ini` déclare les 3 hôtes, répartis en groupes `admin`, `applications`, `databases` et le groupe parent `targets`.
```bash
cat inventory.ini
ansible-inventory --graph
```

### Étape 1.4 : vérifier la connectivité

```bash
ansible all -m ping
```
Résultat attendu :
```
vm-admin        | SUCCESS => { "ping": "pong" }
vm-applications | SUCCESS => { "ping": "pong" }
vm-databases    | SUCCESS => { "ping": "pong" }
```
> Le module `ping` n'est pas un ping ICMP : il valide toute la chaîne SSH → authentification → Python sur la cible.

### Étape 1.5 : exécuter les commandes ad hoc

```bash
ansible all -a "hostname"
ansible all -a "whoami"      # ubuntu partout (root avec -b)
ansible all -a "uptime"
```

### Étape 1.6 : relever CPU et RAM des cibles

```bash
# Pipes => module shell obligatoire (le module command par défaut ne les interprète pas)
ansible targets -m shell -a "lscpu | grep '^CPU(s)'"
ansible targets -m shell -a "free -m | grep Mem"
ansible targets -a "nproc"   # fiable dans un conteneur (lscpu peut afficher l'hôte)

# Version « Ansible native » : les facts
ansible targets -m setup -a "filter=ansible_processor_vcpus"
ansible targets -m setup -a "filter=ansible_memtotal_mb"
```

### Étape 1.7 : générer le rapport comparatif

```bash
ansible-playbook playbooks/check.yml
cat reports/comparaison.md
```

### Étape 1.8 : documenter les différences

Reporte tes valeurs dans [`docs/analyse.md`](docs/analyse.md). Résultat attendu :

| Critère | vm-applications | vm-databases |
|---|---|---|
| vCPU | 1 | 2 |
| RAM totale | ~1024 Mo | ~2048 Mo |

**Raccourcis depuis le VPS :** `make ping`, `make adhoc`, `make report` (rapatrie `docs/comparaison.md`).

---

## Partie 2 : playbook de préparation (`playbook_setup.yml`)

**Énoncé :** créer un fichier `demo.txt` contenant « Bienvenue sur le serveur Ansible. », puis écrire un playbook `playbook_setup.yml` avec `become: yes` qui crée le dossier `/opt/startup`, y copie `demo.txt` avec les permissions `0600` et installe le paquet `htop`. Exécuter le playbook.

### Étape 2.1 : vérifier le fichier source

```bash
cat playbooks/files/demo.txt
```
Le fichier est placé dans `playbooks/files/` : Ansible le trouve automatiquement avec `src: demo.txt`.

### Étape 2.2 : lire le playbook

```bash
cat playbooks/playbook_setup.yml
```

| Tâche | Module | Résultat |
|---|---|---|
| Créer `/opt/startup` | `file` | dossier `root:root`, `0755` |
| Copier `demo.txt` | `copy` | `/opt/startup/demo.txt`, `root:root`, **`0600`** |
| Installer `htop` | `apt` | paquet présent (cache apt rafraîchi s'il date de plus d'1 h) |
| Contrôler le résultat | `stat` + `assert` | le playbook échoue si le fichier ou ses droits ne sont pas conformes |

### Étape 2.3 : vérifier la syntaxe

```bash
ansible-playbook playbooks/playbook_setup.yml --syntax-check
```

### Étape 2.4 : simuler l'exécution (rien n'est modifié)

```bash
ansible-playbook playbooks/playbook_setup.yml --check --diff
```
Résultat attendu, au premier passage :
- `Créer le dossier /opt/startup` et `Copier demo.txt` sont `changed`, et le `--diff` montre `state: absent` → `state: directory`, puis le contenu du fichier ;
- `Installer htop` est `ok` : **htop est déjà présent** dans les images Ubuntu Server ;
- les 4 tâches de vérification sont `skipping` ;
- le récapitulatif affiche `failed=0`.

> **Pourquoi les vérifications sont ignorées en `--check` ?** En simulation, Ansible **annonce** ce qu'il ferait mais ne crée rien. Une vérification lancée juste après chercherait donc un fichier qui n'existe pas encore, et l'`assert` échouerait. Le playbook regroupe ses vérifications dans un `block` conditionné par `when: not ansible_check_mode`, la variable qu'Ansible met à `true` en mode simulation.

### Étape 2.5 : exécuter le playbook

```bash
ansible-playbook playbooks/playbook_setup.yml
```
Résultat attendu : `failed=0` et le message `demo.txt présent, propriétaire root, permissions 0600`.

### Étape 2.6 : vérifier l'idempotence

```bash
ansible-playbook playbooks/playbook_setup.yml
```
Le second passage doit afficher **`changed=0`** : rien n'est refait si l'état est déjà conforme.

### Étape 2.7 : contrôler le résultat à la main

```bash
ansible targets -b -a "ls -l /opt/startup"         # -rw------- 1 root root ... demo.txt
ansible targets -b -a "cat /opt/startup/demo.txt"  # -b obligatoire
ansible targets -a "cat /opt/startup/demo.txt"     # sans -b : Permission denied (attendu)
ansible targets -a "htop --version"
```
> Avec `0600`, seul root peut lire le fichier. L'échec sans `-b` prouve que les permissions sont bien appliquées.

**Raccourcis depuis le VPS :** `make setup-dry`, `make setup`, `make verify-setup`.

---

## Partie 3 : collecte d'informations (`playbook_sysinfo.yml`)

**Énoncé :** créer un playbook `playbook_sysinfo.yml` avec `gather_facts: yes` et une variable `machine_tag` qui vaut `"generic"` par défaut si elle est absente. Créer un fichier local `sysinfo.txt` contenant, pour chaque machine : Machine, OS & version, RAM, tag.

### Étape 3.1 : voir où est défini `machine_tag`

```bash
grep machine_tag inventory.ini
```
Seul `vm-databases` a un tag (`machine_tag=database`). `vm-admin` et `vm-applications` n'en ont pas : ils doivent recevoir `generic`.

### Étape 3.2 : lire le playbook et le modèle

```bash
cat playbooks/playbook_sysinfo.yml
cat playbooks/templates/sysinfo.txt.j2
```
- `gather_facts: yes` récupère automatiquement l'OS, la RAM, les CPU, etc.
- `set_fact` + `machine_tag | default('generic')` applique la valeur par défaut.
- Le module `template` avec `delegate_to: localhost` et `run_once: true` écrit **un seul fichier, en local sur `vm-admin`**.

### Étape 3.3 : vérifier la syntaxe

```bash
ansible-playbook playbooks/playbook_sysinfo.yml --syntax-check
```

### Étape 3.4 : exécuter le playbook

```bash
ansible-playbook playbooks/playbook_sysinfo.yml
```

### Étape 3.5 : lire le fichier généré

```bash
cat reports/sysinfo.txt
```
Résultat attendu :
```
========================================
Machine      : vm-admin
OS & version : Ubuntu 24.04
RAM          : 512 Mo
Tag          : generic
========================================
Machine      : vm-applications
OS & version : Ubuntu 24.04
RAM          : 1024 Mo
Tag          : generic
========================================
Machine      : vm-databases
OS & version : Ubuntu 24.04
RAM          : 2048 Mo
Tag          : database
========================================
```

### Étape 3.6 : tester la priorité des variables

```bash
ansible-playbook playbooks/playbook_sysinfo.yml -e machine_tag=lab
grep Tag reports/sysinfo.txt      # lab partout : -e a la priorité la plus haute
ansible-playbook playbooks/playbook_sysinfo.yml   # revenir à l'état normal
```

### Étape 3.7 : vérifier l'idempotence

Relance le playbook une seconde fois : il doit afficher **`changed=0`**.

> **Piège évité :** `vars: { machine_tag: generic }` au niveau du play écraserait la valeur de l'inventaire, car les variables de play sont prioritaires sur les variables d'inventaire. Et `machine_tag: "{{ machine_tag | default('generic') }}"` provoque une boucle récursive. Le playbook passe donc par une variable intermédiaire (`set_fact`).

**Raccourci depuis le VPS :** `make sysinfo` (rapatrie `docs/sysinfo.txt`).

---

## Partie 4 : actions ciblées par machine (`playbook_cibles.yml`)

**Énoncé :** installer `nginx` uniquement sur `vm-applications`, créer un utilisateur `backup` uniquement sur `vm-databases` et afficher un message de debug uniquement sur `vm-admin`.

**Principe :** un seul fichier contenant **trois plays**. Chaque play vise un groupe de l'inventaire avec `hosts:` (`applications`, `databases`, `admin`), donc une tâche ne peut pas s'exécuter sur la mauvaise machine.

### Étape 4.1 : synchroniser le projet (sur le VPS)

```bash
make sync
make shell
cd ~/ansible
```

### Étape 4.2 : lire le playbook

```bash
cat playbooks/playbook_cibles.yml
```

| Play | `hosts:` | Machine | Tâches |
|---|---|---|---|
| 1 | `applications` | vm-applications | `apt` nginx → `service` started/enabled → test HTTP `uri` depuis vm-admin |
| 2 | `databases` | vm-databases | `user` backup (avec un commentaire « géré par Ansible ») |
| 3 | `admin` | vm-admin | `debug` d'un message |

### Étape 4.3 : vérifier la syntaxe

```bash
ansible-playbook playbooks/playbook_cibles.yml --syntax-check
```

### Étape 4.4 : vérifier qui fait quoi, avant d'exécuter

```bash
ansible-playbook playbooks/playbook_cibles.yml --list-hosts
```
Résultat attendu : un seul hôte par play.
```
play #1 (applications): ...   hosts (1): vm-applications
play #2 (databases): ...      hosts (1): vm-databases
play #3 (admin): ...          hosts (1): vm-admin
```

### Étape 4.5 : simuler l'exécution

```bash
ansible-playbook playbooks/playbook_cibles.yml --check --diff
```
Résultat attendu, tant que nginx n'est pas encore installé :
- `Installer nginx` est `changed` ;
- la tâche `Arrêter la simulation si nginx n'est pas encore installé` termine la simulation pour `vm-applications` ;
- le récapitulatif affiche `failed=0` pour les 3 machines.

> En simulation, nginx n'est pas réellement installé : démarrer son service ou interroger sa page échouerait forcément. Le playbook arrête donc proprement la simulation pour cette machine avec `meta: end_host`. Une fois nginx installé, `--check` va jusqu'au bout et ne montre plus que les vrais écarts.

### Étape 4.6 : exécuter le playbook

```bash
ansible-playbook playbooks/playbook_cibles.yml
```
Résultat attendu : `failed=0` pour les 3 machines, le message de debug affiché **uniquement** pour `vm-admin`, et `uid=34` affiché pour `backup`.

### Étape 4.7 : vérifier nginx

```bash
ansible all -m shell -a "dpkg -s nginx >/dev/null 2>&1 && echo 'nginx : installé' || echo 'nginx : absent'"
curl -sI http://vm-applications | head -n1     # HTTP/1.1 200 OK
```
Résultat attendu : `installé` seulement sur `vm-applications`, `absent` ailleurs.

### Étape 4.8 : vérifier l'utilisateur backup

```bash
ansible all -a "getent passwd backup"
```
Résultat attendu :
```
vm-admin        | backup:x:34:34:backup:/var/backups:/usr/sbin/nologin
vm-applications | backup:x:34:34:backup:/var/backups:/usr/sbin/nologin
vm-databases    | backup:x:34:34:Compte de sauvegarde - géré par Ansible:/var/backups:/usr/sbin/nologin
```

> **Piège Ubuntu :** le compte système `backup` (uid 34) **existe déjà par défaut** sur toutes les machines Debian/Ubuntu. `id backup` répond donc partout et ne prouve rien. Le playbook ajoute un commentaire (champ GECOS) : seul `vm-databases` l'affiche, ce qui prouve qu'Ansible n'a agi que sur cette machine. Si l'énoncé exige un compte entièrement nouveau, il faut choisir un autre nom (ex. `svc-backup`).

### Étape 4.9 : vérifier l'idempotence

```bash
ansible-playbook playbooks/playbook_cibles.yml
```
Le second passage doit afficher **`changed=0`** partout.

### Pour aller plus loin : la variante avec `when`

On peut aussi tout mettre dans un seul play `hosts: all` et filtrer chaque tâche avec une condition :
```yaml
- name: Installer nginx
  ansible.builtin.apt:
    name: nginx
  when: inventory_hostname in groups['applications']
```
Cette variante fonctionne, mais les tâches apparaissent en `skipping` sur les autres machines, et l'intention est moins lisible. On préfère des plays séparés, ou des **rôles** dès que le projet grandit.

**Raccourcis depuis le VPS :** `make cibles`, `make verify-cibles`.

---

## Partie 5 : utilisateurs, groupes et clés SSH (`playbook_users.yml`)

**Énoncé :** créer `deploy` sur `vm-applications`, `monitoring` sur `vm-admin` et `backup` sur `vm-databases`. Chaque utilisateur doit être défini dans le bloc des variables, appartenir au groupe correspondant (`deploy`, `monitoring`, `backup`) et avoir une clé SSH spécifique dans `keys/`.

**Principe :**
- Tous les utilisateurs sont décrits dans **une seule liste `lab_users`**, dans le bloc `vars:` du playbook (nom, groupe, machine, commentaire).
- Le play s'exécute sur `hosts: all`. Chaque machine filtre la liste avec `selectattr('host', 'equalto', inventory_hostname)` pour ne garder que **son** utilisateur.
- Les paires de clés sont générées **une seule fois, sur vm-admin**, dans `keys/` (`delegate_to: localhost` + `run_once`). Seule la **clé publique** part sur la cible : la clé privée ne quitte jamais le control node.

```
vm-admin:~/ansible/keys/
├── deploy        deploy.pub       → /home/deploy/.ssh/authorized_keys      (vm-applications)
├── monitoring    monitoring.pub   → /home/monitoring/.ssh/authorized_keys  (vm-admin)
└── backup        backup.pub       → /var/backups/.ssh/authorized_keys      (vm-databases)
```

### Étape 5.1 : synchroniser le projet (sur le VPS)

```bash
make sync         # conserve les clés déjà générées dans keys/
make shell
cd ~/ansible
```

### Étape 5.2 : vérifier la collection `ansible.posix`

Le module `authorized_key` fait partie de la collection `ansible.posix`, incluse dans le paquet apt `ansible` (installée aussi par `make up`).
```bash
ansible-galaxy collection list ansible.posix
# si absente :
ansible-galaxy collection install ansible.posix
```

### Étape 5.3 : lire le bloc des variables

```bash
sed -n '/vars:/,/tasks:/p' playbooks/playbook_users.yml
```

| Utilisateur | Groupe | Machine |
|---|---|---|
| `deploy` | `deploy` | vm-applications |
| `monitoring` | `monitoring` | vm-admin |
| `backup` | `backup` | vm-databases |

### Étape 5.4 : vérifier la syntaxe

```bash
ansible-playbook playbooks/playbook_users.yml --syntax-check
```

### Étape 5.5 : simuler puis exécuter le playbook

```bash
ansible-playbook playbooks/playbook_users.yml --check
```
En simulation, `failed=0` : les clés ne sont pas générées, le dépôt de la clé est sauté tant qu'elle n'existe pas, et les vérifications sont `skipping`.


```bash
ansible-playbook playbooks/playbook_users.yml
```
Ordre des tâches :
1. création du dossier `keys/` et des 3 paires de clés ed25519 (sur vm-admin) ;
2. sélection de l'utilisateur propre à chaque machine ;
3. création du groupe, puis de l'utilisateur (groupe principal, shell `/bin/bash`) ;
4. dépôt de la clé publique dans `authorized_keys` ;
5. vérification par `assert` que chaque utilisateur est dans le bon groupe.

Résultat attendu : `failed=0`, et pour chaque machine un message du type `deploy appartient bien au groupe deploy`.

### Étape 5.6 : vérifier les clés générées

```bash
ls -l keys/
```
Résultat attendu : 3 clés privées en `-rw-------` et 3 clés publiques `.pub`.

### Étape 5.7 : vérifier les utilisateurs et leurs groupes

```bash
ansible all -m shell -a "for u in deploy monitoring backup; do id \$u 2>/dev/null; done"
```
Résultat attendu : `deploy` seulement sur vm-applications, `monitoring` seulement sur vm-admin. `backup` apparaît partout, car c'est un compte système Ubuntu (voir le piège ci-dessous).

### Étape 5.8 : tester la connexion SSH avec chaque clé

```bash
ssh -i keys/deploy     -o StrictHostKeyChecking=accept-new deploy@vm-applications 'whoami; id -gn'
ssh -i keys/monitoring -o StrictHostKeyChecking=accept-new monitoring@localhost   'whoami; id -gn'
ssh -i keys/backup     -o StrictHostKeyChecking=accept-new backup@vm-databases    'whoami; id -gn'
```
Résultat attendu : chaque connexion réussit **sans mot de passe** et affiche le nom de l'utilisateur et son groupe.

Contre-test : une clé ne doit ouvrir que son propre compte.
```bash
ssh -i keys/deploy -o BatchMode=yes backup@vm-databases whoami   # Permission denied (attendu)
```

### Étape 5.9 : vérifier l'idempotence

```bash
ansible-playbook playbooks/playbook_users.yml
```
Le second passage doit afficher **`changed=0`** : les clés ne sont pas régénérées (`creates:`) et les comptes ne sont pas modifiés.

> **Piège Ubuntu (suite de la partie 4) :** le compte système `backup` (uid 34) existe déjà, avec `/usr/sbin/nologin` comme shell et `/var/backups` comme dossier personnel. Pour qu'il puisse se connecter en SSH, le playbook lui donne `/bin/bash`, et sa clé est déposée dans `/var/backups/.ssh/`. En production, on éviterait de modifier un compte système : on créerait plutôt un compte dédié, par exemple `svc-backup`.

> **Sécurité :** `keys/` est exclu de Git (`.gitignore`), et `make sync` le conserve lors des mises à jour. En production, les clés privées seraient stockées dans un coffre-fort (Ansible Vault, HashiCorp Vault, AWS Secrets Manager…).

**Raccourcis depuis le VPS :** `make users`, `make verify-users`.

---

## Partie 6 : nginx et page d'accueil dynamique (`playbook_nginx.yml`)

**Énoncé :** installer Nginx sur `vm-applications`, sauvegarder l'ancien fichier `/var/www/html/index.html` en `.bak`, puis générer dynamiquement une page d'accueil `/var/www/html/index.html` à partir d'un template `index.html.j2`. La page doit afficher le nom de la machine (`inventory_hostname`) et l'environnement (`nginx_env`).

**Ce playbook couvre aussi le TP « Installer Nginx et personnaliser la page par défaut » :**
- installer Nginx sur `vm-applications` → étape 6.6 ;
- sauvegarder l'ancienne page `/var/www/html/index.html` → étapes 6.3 et 6.7 ;
- copier une nouvelle page d'accueil personnalisée depuis un template `index.html.j2` → étapes 6.4 et 6.8 ;
- redémarrer Nginx uniquement si le fichier a été changé → étapes 6.9 et 6.10.

**Principe :**
- `nginx_env` est défini dans **`group_vars/applications.yml`**, chargé automatiquement pour toutes les machines du groupe `applications`.
- La page est produite par le module **`template`**, à partir de `playbooks/templates/index.html.j2`.
- Un **handler** redémarre nginx **uniquement si la page a changé**. Un handler ne s'exécute que lorsqu'une tâche qui le notifie (`notify:`) renvoie `changed`.
- Le playbook vérifie lui-même le résultat : il interroge la page en HTTP depuis vm-admin et contrôle son contenu avec `assert`.

### Étape 6.1 : synchroniser le projet (sur le VPS)

```bash
make sync
make shell
cd ~/ansible
```

### Étape 6.2 : vérifier la variable `nginx_env`

```bash
cat group_vars/applications.yml
ansible applications -m debug -a "var=nginx_env"    # developpement
ansible databases    -m debug -a "var=nginx_env"    # VARIABLE IS NOT DEFINED (normal)
```
La variable n'existe que pour le groupe `applications`.

### Étape 6.3 : observer l'état initial

```bash
ansible applications -b -a "ls -l /var/www/html"
```
> **Piège Ubuntu :** sur une installation neuve, la page par défaut de nginx s'appelle `index.nginx-debian.html` : **`index.html` n'existe pas**. nginx sert le premier fichier trouvé dans l'ordre `index.html`, `index.htm`, `index.nginx-debian.html`. Le playbook sauvegarde donc **la page réellement servie** en `index.html.bak`, qu'elle s'appelle `index.html` ou `index.nginx-debian.html`.

### Étape 6.4 : lire le template et le playbook

```bash
cat playbooks/templates/index.html.j2
cat playbooks/playbook_nginx.yml
```

| Étape du playbook | Module | Détail |
|---|---|---|
| Installer et démarrer nginx | `apt`, `service` | `enabled: true` pour le démarrage automatique |
| Trouver la page actuelle | `stat` + `set_fact` | premier fichier existant parmi `index.html` et `index.nginx-debian.html` |
| Sauvegarder en `.bak` | `copy` (`remote_src: true`, `force: false`) | copie sur la cible ; ne réécrit jamais le `.bak`, donc l'original est conservé |
| Générer `index.html` | `template` + `notify` | affiche `inventory_hostname`, `nginx_env`, l'OS et l'IP |
| Redémarrer nginx | handler `service: restarted` | seulement si la page a changé |
| Contrôler la page | `uri` + `assert` | requête HTTP depuis vm-admin |

### Étape 6.5 : vérifier la syntaxe et simuler

```bash
ansible-playbook playbooks/playbook_nginx.yml --syntax-check
ansible-playbook playbooks/playbook_nginx.yml --check --diff
```
En simulation, si nginx n'est pas encore installé, le playbook s'arrête proprement après la tâche d'installation (`meta: end_host`), avec `failed=0`. S'il est déjà installé (par la partie 4, par exemple), le `--diff` montre le contenu de la nouvelle page, et la vérification HTTP est `skipping`.

### Étape 6.6 : exécuter le playbook

```bash
ansible-playbook playbooks/playbook_nginx.yml
```
Résultat attendu : `failed=0`, la ligne `RUNNING HANDLER [Redémarrer nginx]`, et le message `La page affiche bien « vm-applications » et l'environnement « developpement »`.

### Étape 6.7 : vérifier la sauvegarde

```bash
ansible applications -b -a "ls -l /var/www/html"
```
Résultat attendu :
```
index.html                 ← nouvelle page générée par Ansible
index.html.bak             ← ancienne page d'accueil
index.nginx-debian.html    ← page d'origine du paquet nginx
```

### Étape 6.8 : afficher la page

```bash
curl -s http://vm-applications/ | grep -E "<h1>|class=\"env\""
```
Résultat attendu :
```
<h1>Bienvenue sur vm-applications</h1>
<tr><td>Environnement</td><td><span class="env">developpement</span></td></tr>
```
> Pour la voir dans un navigateur depuis ton poste, ouvre un tunnel SSH vers le VPS. Sur le VPS, récupère l'IP de vm-applications avec `lxc list vm-applications -c 4`, puis, sur ton poste : `ssh -L 8080:<IP_vm-applications>:80 <user>@<IP_du_VPS>`. Ouvre ensuite http://localhost:8080.

### Étape 6.9 : prouver que nginx n'est pas redémarré si rien ne change

1. Noter l'heure du dernier démarrage de nginx :
   ```bash
   ansible applications -b -a "systemctl show nginx -p ActiveEnterTimestamp"
   ```
2. Relancer le playbook sans rien modifier :
   ```bash
   ansible-playbook playbooks/playbook_nginx.yml
   ```
   Résultat attendu : **`changed=0`** et **aucune** ligne `RUNNING HANDLER`.
3. Relire l'heure de démarrage :
   ```bash
   ansible applications -b -a "systemctl show nginx -p ActiveEnterTimestamp"
   ```
   L'heure est **identique** : nginx n'a pas été redémarré.

### Étape 6.10 : prouver que nginx est redémarré quand la page change

1. Modifier l'environnement, ce qui modifie la page générée :
   ```bash
   ansible-playbook playbooks/playbook_nginx.yml -e nginx_env=recette
   ```
   Résultat attendu : la tâche `Générer index.html depuis le template` est `changed`, puis la ligne `RUNNING HANDLER [Redémarrer nginx]` apparaît.
2. Vérifier :
   ```bash
   ansible applications -b -a "systemctl show nginx -p ActiveEnterTimestamp"   # heure mise à jour
   curl -s http://vm-applications/ | grep 'class="env"'                        # recette
   ```
3. Revenir à l'état normal (nouveau redémarrage, car la page change encore) :
   ```bash
   ansible-playbook playbooks/playbook_nginx.yml
   ```

Le fichier `.bak` n'est **jamais** écrasé : il contient toujours la page d'origine (`force: false`).

> **`restarted` ou `reloaded` ?** Le TP demande un redémarrage (`restarted`) : nginx est arrêté puis relancé, ce qui coupe brièvement le service. En production, on préfère souvent `reloaded`, qui relit la configuration sans couper les connexions en cours. Pour un simple changement de fichier HTML, aucun des deux n'est d'ailleurs indispensable, car nginx sert le nouveau fichier immédiatement. Le handler est surtout essentiel après un changement de **configuration** (`/etc/nginx/...`).

> **Variante :** le module `template` a une option `backup: true`. Elle crée une sauvegarde horodatée (`index.html.12345.2026-12-04@15:04:00~`) à chaque modification. C'est utile en production, mais l'énoncé demande un fichier `.bak` fixe.

**Raccourcis depuis le VPS :** `make nginx`, `make verify-nginx`.

---

## Mettre à jour le lab après une modification

Après chaque modification du dossier `ansible/` (nouveau playbook, inventaire…) :

1. **Recopier le dossier dans `vm-admin`** (sur le VPS). Les clés de `keys/` sont conservées :
   ```bash
   make sync
   ```
2. **Lancer le nouveau playbook**, via `make` ou depuis `make shell`.
3. **Versionner :**
   ```bash
   git add .
   git commit -m "feat: <description>"
   git push
   ```

## Nettoyage

```bash
make down      # supprime les 3 machines et libère la RAM du VPS
```

## Dépannage

| Symptôme | Cause probable | Solution |
|---|---|---|
| Pas d'IPv4 dans `lxc list` | Pare-feu k3s/Docker qui bloque le bridge | `sudo iptables -I FORWARD -i lxdbr0 -j ACCEPT` puis `sudo iptables -I FORWARD -o lxdbr0 -j ACCEPT` |
| `UNREACHABLE` / `Permission denied (publickey)` | Clé non déposée | Relancer `make up` (idempotent) |
| `Could not resolve hostname` | IP changée après redémarrage | Relancer `make up` (met à jour `/etc/hosts`) |
| `ansible.cfg` ignoré | Dossier world-writable | `make sync` (corrige les permissions) |
| `Missing sudo password` | sudo demande un mot de passe | Les images LXD Ubuntu ont sudo sans mot de passe ; sinon lancer avec `-K` |
| `Could not get lock /var/lib/apt/lists` | `unattended-upgrades` tourne au premier démarrage | Attendre 1-2 min et relancer |
| `lscpu` affiche le CPU de l'hôte | Comportement des conteneurs | Utiliser `nproc` ou les facts |
| `uri` échoue avec *Connection refused* | nginx pas encore démarré | Relancer le playbook ; vérifier avec `ansible applications -b -a "systemctl status nginx"` |
| `assert` en échec avec `--check` (ancienne version du dépôt) | Vérification lancée sur un fichier que la simulation n'a pas créé | Mettre à jour le dépôt : les vérifications sont maintenant ignorées en `--check` (`when: not ansible_check_mode`) |
| `couldn't resolve module/action 'ansible.posix.authorized_key'` | Collection absente | `ansible-galaxy collection install ansible.posix` |
| `Permission denied (publickey)` avec une clé de `keys/` | Clé régénérée après un `rm` de `keys/` | Relancer `playbook_users.yml` pour déposer la nouvelle clé |
| Page modifiée mais nginx pas redémarré | Le playbook a échoué avant le handler lors d'un passage précédent : au passage suivant, la page ne change plus, donc le handler n'est plus notifié | `ansible applications -b -a "systemctl restart nginx"`, et utiliser `--force-handlers` pour qu'un échec n'empêche pas les handlers déjà notifiés |
| `uri` renvoie 404 ou l'ancienne page | nginx pas rechargé ou cache | `curl -s http://vm-applications/` depuis vm-admin et vérifier `ls -l /var/www/html` |
| Nouveau playbook introuvable dans `vm-admin` | Dossier pas resynchronisé | `make sync` |

## Concepts mis en pratique

| Partie | Concepts |
|---|---|
| 0 | Infrastructure reproductible par script, conteneurs LXD, limites CPU/RAM, clés SSH ed25519 |
| 1 | Inventaire INI et groupes imbriqués (`:children`), `ansible_connection=local`, modules `ping`, `command`, `shell`, `setup`, facts, `hostvars` / `groups`, templating Jinja2 |
| 2 | Escalade de privilèges (`become`), modules `file`, `copy`, `apt`, `stat`, `assert`, mode simulation (`--check --diff`) et variable `ansible_check_mode`, `block` conditionnel, idempotence |
| 3 | `gather_facts`, filtre `default()`, précédence des variables, `set_fact`, module `template`, `delegate_to` / `run_once` |
| 4 | Plusieurs plays dans un playbook, ciblage par groupe (`hosts:`), `--list-hosts`, `meta: end_host`, modules `service`, `user`, `uri`, `become` au niveau du play ou de la tâche, alternative avec `when` |
| 5 | Bloc `vars:` et listes de dictionnaires, filtre `selectattr`, `loop` / `loop_control`, modules `group`, `user`, `ansible.posix.authorized_key`, lookup `file`, `command` + `creates:` (idempotence), collections Ansible |
| 6 | `group_vars/`, module `template` (Jinja2 → HTML), `copy` avec `remote_src` et `force: false`, handlers (`notify`, `meta: flush_handlers`, `restarted` vs `reloaded`), `stat` + `selectattr`, `uri` avec `return_content`, `-e` pour surcharger une variable |

## Sécurité

- `host_key_checking = False` est utilisé **uniquement pour le lab**. En production, il faut garder la vérification des empreintes, par exemple avec `ssh-keyscan` dans `known_hosts`.
- Aucune clé SSH n'est versionnée : elles restent dans `vm-admin`, et le `.gitignore` bloque les clés privées.
