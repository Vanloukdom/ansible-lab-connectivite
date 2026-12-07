# Analyse : vm-applications vs vm-databases

> Remplis les colonnes avec **tes** valeurs relevées (`make adhoc` ou `make report`).
> Les valeurs « attendues » correspondent aux limites définies dans `scripts/setup-lab.sh`.

## 1. Relevés

| Critère | vm-applications | vm-databases | Commande |
|---|---|---|---|
| vCPU (attendu) | 1 | 2 | `ansible targets -a "nproc"` |
| vCPU (relevé) | … | … | |
| RAM totale (attendu) | ~1024 Mo | ~2048 Mo | `ansible targets -m shell -a "free -m \| grep Mem"` |
| RAM totale (relevée) | … | … | |
| RAM disponible | … | … | |
| Uptime | … | … | `ansible all -a "uptime"` |
| Utilisateur Ansible | ubuntu | ubuntu | `ansible all -a "whoami"` |

## 2. Différences observées

`vm-databases` dispose de **deux fois plus de vCPU et de RAM** que `vm-applications`.

## 3. Justification du dimensionnement

**Serveur de bases de données (`vm-databases`)**
- La RAM est la ressource critique : cache des pages de données, buffers (ex. `shared_buffers` sous PostgreSQL, `innodb_buffer_pool_size` sous MySQL). Plus la base tient en mémoire, moins elle sollicite le disque.
- Plusieurs cœurs permettent de traiter des requêtes concurrentes et d'exploiter le parallélisme des requêtes.
- Une base de données est **stateful** : on la scale surtout **verticalement** (plus de CPU/RAM sur la même machine).

**Serveur d'applications (`vm-applications`)**
- Une application web est généralement **stateless** : on la scale **horizontalement** (plusieurs petites instances derrière un load balancer) plutôt que d'agrandir une seule machine.
- Un dimensionnement modeste par instance est donc cohérent.

## 4. Points techniques relevés pendant le TP

- **`command` vs `shell`** : `ansible all -a "lscpu | grep ..."` échoue, car le module par défaut `command` n'interprète pas les pipes. Il faut `-m shell`.
- **Conteneurs et ressources** : dans un conteneur LXD, `free` est virtualisé par lxcfs et reflète la limite. `lscpu` peut afficher le nombre de CPU de l'hôte. `nproc` et le fact `ansible_facts.processor_vcpus` sont plus fiables.
- **Module `ping`** : ce n'est pas un ping ICMP. Il valide la chaîne complète SSH → authentification → Python sur la cible.
- **`host_key_checking = False`** : acceptable en lab, à proscrire en production (risque d'attaque man-in-the-middle).
