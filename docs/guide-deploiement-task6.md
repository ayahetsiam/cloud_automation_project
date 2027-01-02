# Task 6 : déployer Quincaillerie de A à Z (Team G)

Ces étapes permettent à n'importe quel membre de l'équipe de refaire seul tout le déploiement de la Task 6, depuis un cluster Proxmox où rien n'existe encore jusqu'aux tests de panne. Toutes les commandes ont tourné telles quelles lors de notre déploiement des 27 et 28/12/2026.

Le code final se trouve aussi dans le dépôt : à la racine pour OpenTofu, dans `ansible/` pour Ansible. Les sorties obtenues à chaque étape sont dans `docs/journal-task6.md`, et les captures d'écran dans `docs/preuves/`.

## Sommaire

- [Ce qu'on construit](#ce-quon-construit)
- [Comment lire les étapes](#comment-lire-les-étapes)
- [Règles de sécurité](#règles-de-sécurité)
- [Étape 0 : prérequis et valeurs](#étape-0--prérequis-et-valeurs)
- [Étape 1 : inventaire du cluster](#étape-1--inventaire-du-cluster)
- [Étape 2 : supprimer un ancien essai (si besoin)](#étape-2--supprimer-un-ancien-essai-si-besoin)
- [Étape 3 : template et jeton d'OpenTofu](#étape-3--template-et-jeton-dopentofu)
- [Étape 4 : la machine de gestion](#étape-4--la-machine-de-gestion)
- [Étape 5 : OpenTofu crée les 7 conteneurs](#étape-5--opentofu-crée-les-7-conteneurs)
- [Étape 6 : préparer Ansible](#étape-6--préparer-ansible)
- [Étape 7 : passerelle Internet sur le load balancer](#étape-7--passerelle-internet-sur-le-load-balancer)
- [Étape 8 : cluster Galera](#étape-8--cluster-galera)
- [Étape 9 : WordPress sur les 3 serveurs web](#étape-9--wordpress-sur-les-3-serveurs-web)
- [Étape 10 : HAProxy et HTTPS](#étape-10--haproxy-et-https)
- [Étape 11 : tests de panne et preuves](#étape-11--tests-de-panne-et-preuves)
- [Étape 12 : démonstration en couleurs (facultatif)](#étape-12--démonstration-en-couleurs-facultatif)
- [Étape 13 : mettre le code dans le dépôt](#étape-13--mettre-le-code-dans-le-dépôt)
- [Dépannage](#dépannage)
- [Démonter ou recommencer](#démonter-ou-recommencer)
- [Limites connues](#limites-connues)

---

## Ce qu'on construit

Un site WordPress réparti sur 7 conteneurs LXC Ubuntu 24.04 non privilégiés, posés sur les 3 serveurs du cluster StudiCloud (sc-pm-03, sc-pm-04, sc-pm-05). Un 8e conteneur, la machine de gestion, sert de poste de commande : c'est de là qu'on lance OpenTofu et Ansible.

```
        Réseau public de l'université (192.168.116.0/22), passerelle 192.168.119.254
              |                                        |
   team-g-lxc-80 (gestion)                  team-g-lxc-81 (load balancer)
   192.168.118.103                          192.168.118.104
   OpenTofu, Ansible                        HAProxy (80, 443), passerelle NAT
                                              |                     |
                                VLAN35 10.35.0.0/24          VLAN36 10.36.0.0/24
                                  (serveurs web)              (bases de données)
                                              |                     |
                        team-g-lxc-82, 83, 84 (WordPress) -- team-g-lxc-85, 86, 87 (Galera)
```

| Rôle | VMID | Nom | Serveur | Adresses |
|---|---|---|---|---|
| Machine de gestion | 2680 | team-g-lxc-80 | sc-pm-03 | 192.168.118.103 |
| Load balancer | 2681 | team-g-lxc-81 | sc-pm-03 | 192.168.118.104 (public), 10.35.0.1, 10.36.0.1 |
| WordPress 1 | 2682 | team-g-lxc-82 | sc-pm-03 | 10.35.0.11, 10.36.0.11 |
| WordPress 2 | 2683 | team-g-lxc-83 | sc-pm-04 | 10.35.0.12, 10.36.0.12 |
| WordPress 3 | 2684 | team-g-lxc-84 | sc-pm-05 | 10.35.0.13, 10.36.0.13 |
| Galera 1 | 2685 | team-g-lxc-85 | sc-pm-03 | 10.36.0.21 |
| Galera 2 | 2686 | team-g-lxc-86 | sc-pm-04 | 10.36.0.22 |
| Galera 3 | 2687 | team-g-lxc-87 | sc-pm-05 | 10.36.0.23 |

Le principe :
- Les visiteurs ne parlent qu'au load balancer. HAProxy chiffre en HTTPS et répartit les visites entre les 3 WordPress, à tour de rôle.
- L'administration (`/wp-admin`, `/wp-login.php`) et les images envoyées (`/wp-content/uploads`) vont toujours vers WordPress 1, parce que les images ne sont enregistrées que sur lui. WordPress 2 et 3 n'y servent que de secours.
- Chaque WordPress parle à la base Galera de son propre serveur physique. Galera garde les 3 bases identiques : ce qui est écrit sur l'une est recopié tout de suite sur les deux autres.
- Les conteneurs des VLAN n'ont pas d'adresse publique. Ils sortent sur Internet (pour `apt`) en passant par le load balancer, qui fait le NAT. Rien n'entre depuis le réseau public vers les VLAN.
- Chaque serveur Proxmox porte un WordPress et une base : on peut perdre un serveur entier sans que le site s'arrête.

## Comment lire les étapes

Chaque étape donne quatre repères :
- **Où :** dans quel terminal ou quel écran on travaille ;
- **Faire :** la commande à copier, ou les clics ;
- **Attendu :** ce qui doit s'afficher. On ne passe pas à la suite tant qu'on ne l'a pas ;
- **Si ça bloque :** renvoi au [dépannage](#dépannage).

### Les trois endroits où l'on tape

| Nom dans le guide | C'est quoi | Comment l'ouvrir | Invite |
|---|---|---|---|
| **Shell root** | le terminal d'un serveur Proxmox, avec tous les droits | interface Proxmox connectée en `root` (royaume Linux PAM), clic sur sc-pm-03, puis `>_ Shell` | `root@sc-pm-03:~#` |
| **PC** | PowerShell sur votre PC, par exemple dans le terminal de VS Code | VS Code, menu Terminal | `PS C:\...>` |
| **Gestion** | la machine de gestion `team-g-lxc-80` | depuis le PC : `ssh root@192.168.118.103` (après l'étape 4.5) ; avant : Shell root puis `pct enter 2680` | `root@team-g-lxc-80:~#` |

**Avant chaque bloc, regardez l'invite.** La moitié des erreurs qu'on a eues venaient d'un bloc collé au mauvais endroit : une commande Linux dans PowerShell, un `scp` du PC lancé dans la session SSH, une vérification lancée dans le Shell root au lieu de Gestion.

Le Shell root ne sert qu'aux étapes 1 à 4. Ensuite, tout se fait depuis Gestion, et OpenTofu passe par un jeton à droits limités.

### Coller des commandes

- **Shell de Proxmox (dans le navigateur) :** `Ctrl+Maj+V`, ou clic droit puis Coller.
- **Terminal de VS Code sous Windows :** quand on colle un long bloc, l'affichage se mélange (les lignes s'écrivent les unes sur les autres). C'est seulement l'affichage : les commandes sont bien reçues. Vérifiez le résultat avec `ls` ou `cat` plutôt que de recoller le bloc plusieurs fois.
- **Copiez les commandes depuis le fichier `docs/guide-deploiement-task6.md`, jamais depuis un PDF.** Un PDF coupe les longues lignes et peut perdre les espaces en début de ligne, ce qui casse les commandes et le YAML.
- **Interface Proxmox en allemand :** Shutdown = Herunterfahren, Stop = Stopp, Reboot = Neustart, Task History = Aufgabenverlauf, Logout = Abmelden.

## Règles de sécurité

Quatre secrets interviennent dans ce déploiement. Aucun ne va dans un fichier du dépôt, dans une capture d'écran, dans un message de groupe ou dans un chat :

| Secret | D'où il vient | Où le ranger |
|---|---|---|
| Mot de passe root de Proxmox | donné par le prof | ne pas le noter ailleurs que dans un gestionnaire de mots de passe |
| Jeton API `team-g-service@pve!tofu=...` | étape 3.3, affiché une seule fois | gestionnaire de mots de passe (ou coffre de l'équipe) |
| Mot de passe root de la machine de gestion | choisi à l'étape 4.2 | gestionnaire de mots de passe |
| Mot de passe du coffre Ansible | choisi à l'étape 6.2 | gestionnaire de mots de passe, et `/root/.vault_pass` sur Gestion |

Le mot de passe de la base et celui de l'administrateur WordPress sont générés au hasard à l'étape 6.2 et rangés dans le coffre chiffré. On peut lire celui de l'admin quand on en a besoin (étape 10.4).

Autres règles :
- Un fichier qui finit par `.pub` est public : on peut le montrer et le copier. Le même nom sans `.pub` est une clé privée et ne se montre jamais.
- Ne jamais écrire le jeton dans une ligne de commande. On le colle uniquement à l'invite `Jeton :`, qui ne l'affiche pas.
- Recadrer les captures d'écran : pas de barre de favoris, pas de nom d'utilisateur Windows, pas de notification.
- Ne jamais toucher aux machines des autres équipes, ni aux machines des Tasks précédentes de la Team G (2609, 2666, les VM 26xx), ni à 2601, 2602 et 2607.

---

## Étape 0 : prérequis et valeurs

### 0.1 Ce qu'il faut avoir

- Un PC avec PowerShell (Windows 10/11, `ssh` et `scp` y sont déjà) ou un terminal Linux/macOS. VS Code est pratique mais pas obligatoire.
- Hors campus : le VPN de l'université activé.
- L'adresse de l'interface Proxmox : `https://sc-pm-03.s-cloud.hof-university.de:8006`.
- Le mot de passe root de Proxmox (royaume Linux PAM), donné par le prof. Il ne sert qu'aux étapes 1 à 4.
- L'accès au compte d'équipe `team-g-service@pve` (royaume « Proxmox VE authentication server »).
- L'accord de l'équipe avant toute suppression (étape 2).

### 0.2 Les valeurs utilisées

| Valeur | Chez nous | Où on la vérifie |
|---|---|---|
| Serveur d'entrée de l'API | `sc-pm-03.s-cloud.hof-university.de` | barre d'adresse du navigateur |
| VLAN des serveurs web / des bases | `vlan35` / `vlan36`, en minuscules, zone SDN `vlanzone` | 1.2 |
| Stockage des disques | `trueNAS-3` (stockage attribué à la Team G) | 1.3 |
| Numéros des conteneurs | bloc libre 2680 à 2687 | 1.4 et 1.6 |
| IP publique de la machine de gestion | `192.168.118.103` | 1.5 et 1.6 |
| IP publique du load balancer | `192.168.118.104` | 1.5 et 1.6 |
| Template | `local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst` | 3.1 |
| Passerelle et DNS du réseau public | `192.168.119.254`, DNS `192.168.119.251` et `192.168.119.252` | donnés par le cours |

Si l'inventaire de l'étape 1 montre qu'une de ces valeurs est prise, choisissez-en une autre et reportez-la partout où elle apparaît :

| Si vous changez... | ...modifiez aussi |
|---|---|
| les numéros (2680 à 2687) | 3.3 (droits du jeton sur `/vms/<id>`), 4.1 et 4.2 (`pct create`, `pct enter`), 5.1 (`vmid` dans `main.tf` ; les noms se calculent seuls : `vmid - 2600`), 5.2, 6.1 (noms de l'inventaire), 8.2 et 8.3 (noms des nœuds Galera), 9 à 12 (noms dans les tests), 12 (clés de `demo_colors`) |
| l'IP de gestion | 4.1, 4.5, 6.1 (`mgmt_ip` dans `group_vars/all/main.yml`) |
| l'IP du load balancer | 5.1 (`public_ip` dans `terraform.tfvars`), 6.1 (`inventory.ini`, deux fois, et `lb_public_ip`), tests des étapes 10 et 11 |
| le stockage | 3.3 (droit du jeton), 4.1, 5.1 (`container_storage`) |
| les VLAN | 3.3 (droits du jeton), 5.1 (`vlan_app`, `vlan_db`) |

---

## Étape 1 : inventaire du cluster

### 1.1 Se connecter en root

**Où :** navigateur.

1. Ouvrir l'interface Proxmox. Si une session est ouverte avec le compte d'équipe : en haut à droite, cliquer sur le nom, puis Logout (Abmelden).
2. Se connecter avec User name = `root`, le mot de passe du prof, Realm = **Linux PAM standard authentication**.
3. Colonne de gauche : Datacenter, puis **sc-pm-03**, puis **>_ Shell**.

**Attendu :** un terminal noir avec `root@sc-pm-03:~#`. S'il demande un login, la connexion n'est pas en root : recommencer en choisissant bien Linux PAM.

### 1.2 à 1.5 Relever l'état du cluster

**Où :** Shell root. **Faire :** copier le bloc entier.

```bash
echo "=== 1.2 VLAN"; grep -i -A3 -E 'vnet: VLAN3[5-9]' /etc/pve/sdn/vnets.cfg
echo "=== 1.3 Stockages"; pvesm status --content rootdir
echo "=== 1.3 Droits de l'equipe"; pveum acl list | grep -i team-g
echo "=== 1.4 Machines 26xx"
for f in /etc/pve/nodes/*/lxc/26*.conf /etc/pve/nodes/*/qemu-server/26*.conf; do
  [ -e "$f" ] || continue
  id=$(basename "$f" .conf); node=$(echo "$f" | cut -d/ -f5)
  name=$(grep -E '^(hostname|name):' "$f" | head -1 | awk '{print $2}')
  echo "$f" | grep -q /lxc/ && type=LXC || type=VM
  echo "$id  $type  $node  $name"
done | sort
echo "=== 1.5 IP deja utilisees"; grep -rhoE '192\.168\.118\.(10[1-9]|11[0-9]|120)' /etc/pve/nodes/*/qemu-server/ /etc/pve/nodes/*/lxc/ | sort -u
```

**Attendu et ce qu'on en tire :**
- **1.2 :** des blocs `vnet: vlan35` ... `tag 35`, `zone vlanzone`. Les noms sont en minuscules (`vlan35`, `vlan36`) et la zone s'appelle `vlanzone`, en minuscules aussi. C'est important pour les droits de l'étape 3.3, parce que Proxmox distingue les majuscules.
- **1.3 :** les stockages actifs (`local`, `local-lvm`, `trueNAS-1`, `trueNAS-2`, `trueNAS-3`...). Ne choisissez pas le premier venu : la liste des droits montre que le groupe `g-team-g` a **PVEDatastoreAdmin sur `/storage/trueNAS-3`**. C'est le stockage attribué à l'équipe, partagé entre les 3 serveurs : on prend `trueNAS-3`.
- **1.4 :** une ligne par machine 26xx (numéro, type, serveur, nom). Repérer les conteneurs d'un ancien essai de la Task 6 (étape 2) et vérifier que le bloc 2680 à 2687 n'apparaît pas. Faire une capture : c'est la preuve de l'état de départ.
- **1.5 :** les adresses de la plage .101 à .120 déjà écrites dans une configuration. Les deux IP choisies ne doivent pas y être.

### 1.6 Confirmer les numéros, le stockage et les IP

Une adresse peut être utilisée par une machine qui n'est pas dans Proxmox, et un numéro peut être réservé ailleurs : on demande au cluster lui-même.

**Où :** Shell root.

```bash
echo "=== Numeros"; for id in $(seq 2680 2687); do pvesh get /cluster/nextid --vmid $id >/dev/null 2>&1 && echo "$id libre" || echo "$id PRIS"; done
echo "=== Stockage"; grep -A6 'trueNAS-3' /etc/pve/storage.cfg
echo "=== IP"; for ip in 103 104; do ping -c1 -W1 -q 192.168.118.$ip >/dev/null 2>&1 && echo ".$ip REPOND : prise" || echo ".$ip ne repond pas"; ip neigh show 192.168.118.$ip; done
```

**Attendu :**
- 8 lignes `libre` ;
- `trueNAS-3` de type `nfs`, avec `rootdir` dans `content` et **sans** ligne `nodes` (donc disponible sur les 3 serveurs) ;
- `.103 ne repond pas` et `.104 ne repond pas`, et aucune ligne `lladdr` pour ces adresses (personne ne répond en ARP).

Si un numéro est pris ou si une IP répond : choisir une autre valeur, et la reporter partout (tableau de l'étape 0.2). Si un numéro du bloc appartient à une autre machine que l'ancien essai, le signaler à l'équipe avant de continuer.

---

## Étape 2 : supprimer un ancien essai (si besoin)

À faire **seulement** si l'inventaire 1.4 montre des conteneurs d'un ancien essai de la Task 6, et **seulement avec l'accord de l'équipe**. La suppression est définitive. Chez nous, il s'agissait de 2690 à 2697 (`team-g-loadbalancer-01`, `team-g-wordpress-01`... `team-g-datastore-03`) ; ils n'existent plus.

**Où :** Shell root. **Faire :** remplacer la liste `IDS` par les numéros relevés en 1.4, rien d'autre, puis copier le bloc.

```bash
IDS="2690 2691 2692 2693 2694 2695 2696 2697"   # <- les numeros de l'ancien essai, rien d'autre
for id in $IDS; do
  line=$(grep "\"$id\"" /etc/pve/.vmlist | grep '"lxc"')
  [ -z "$line" ] && { echo "$id : absent ou pas un LXC, ignore"; continue; }
  node=$(echo "$line" | grep -o '"node": *"[^"]*"' | cut -d'"' -f4)
  echo "$id sur $node : arret puis suppression"
  pvesh create /nodes/$node/lxc/$id/status/stop >/dev/null 2>&1; sleep 5
  pvesh delete /nodes/$node/lxc/$id --purge 1
done
for id in $IDS; do grep -q "\"$id\"" /etc/pve/.vmlist && echo "$id existe encore"; done; echo "Verification terminee"
```

**Attendu :** une ligne de suppression par numéro, puis seulement `Verification terminee`, sans aucun « existe encore ». Relancer le bloc 1.4 : les anciens numéros ont disparu, et les autres machines sont intactes.

**Important :** si cet ancien essai avait été créé par OpenTofu depuis un autre dossier (sur un PC ou dans un ancien dépôt), ce dossier ne doit plus jamais servir. Son fichier d'état décrit des conteneurs qui n'existent plus, et un `tofu destroy` ou `tofu apply` lancé depuis là pourrait toucher aux nouveaux.

---

## Étape 3 : template et jeton d'OpenTofu

### 3.1 Le template Ubuntu sur les 3 serveurs

**Où :** Shell root de sc-pm-03.

```bash
pveam update
pveam available --section system | grep ubuntu-24.04
```

**Attendu :** une ligne `system ubuntu-24.04-standard_24.04-2_amd64.tar.zst`. Si le nom diffère, utiliser le nom affiché ici et à l'étape 5.1.

Puis le télécharger sur les 3 serveurs (ils se connectent entre eux en SSH sans mot de passe) :

```bash
T=ubuntu-24.04-standard_24.04-2_amd64.tar.zst
for n in sc-pm-03 sc-pm-04 sc-pm-05; do
  echo "== $n"
  ssh -o StrictHostKeyChecking=accept-new root@$n "pveam update >/dev/null; pveam download local $T; pveam list local | grep ubuntu-24.04"
done
```

**Attendu :** pour chaque serveur, la ligne `local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst` (environ 135 Mo), ou le message `got correct file already, no need to download` s'il était déjà là.

### 3.2 Pourquoi un jeton à droits séparés

Dans la configuration du cours, le compte `team-g-service@pve` (comme les comptes de service de toutes les équipes) a le rôle **PVEAdmin sur `/`**, c'est-à-dire sur tout le cluster, machines des autres équipes comprises. On n'y touche pas.

Un jeton créé avec `--privsep 0` aurait exactement les mêmes pouvoirs que le compte. Une faute de frappe dans `main.tf` (un 2601 au lieu de 2681) pourrait alors modifier ou supprimer la machine d'une autre équipe. On crée donc le jeton avec **`--privsep 1`** : ses droits effectifs sont limités à ceux qu'on lui donne explicitement, et Proxmox répond « 403 refusé » pour tout le reste.

On ne donne **aucun droit supplémentaire au compte lui-même**. Sur Proxmox, un droit posé sur un chemin précis remplace celui hérité de `/` : ajouter des droits ciblés au compte aurait **réduit** ses droits sur ces chemins (par exemple, plus d'envoi de template sur `local`).

Les droits du conteneur sont posés **numéro par numéro** (`/vms/2681` à `/vms/2687`), pas sur le pool `p-team-g`. Sur ce cluster, le droit posé sur le pool ne s'applique pas aux conteneurs du pool pour un jeton à droits séparés. La création passerait, mais démarrer, modifier ou supprimer un conteneur échouerait juste après. Le droit par numéro marche, et il est plus sûr : le jeton ne peut toucher qu'à nos 7 conteneurs, pas aux autres machines du pool.

### 3.3 Créer le jeton et lui donner ses droits

**Où :** Shell root. **Pas de capture de ce premier bloc** : il affiche le secret.

```bash
pveum user list | grep team-g-service
pveum user token list team-g-service@pve
pveum user token add team-g-service@pve tofu --privsep 1
```

**Attendu :**
- une ligne `team-g-service@pve` (le compte existe) ;
- la liste des jetons existants. Un ancien jeton `tofu-g` peut y figurer : on n'y touche pas ;
- un tableau avec `full-tokenid` = `team-g-service@pve!tofu`, `privsep` = 1, et `value` = le secret (une suite comme `a1b2c3d4-....`).

**Le secret ne s'affiche qu'une seule fois.** Copiez la valeur `value` dans votre gestionnaire de mots de passe, puis tapez `clear` pour l'effacer de l'écran. Le jeton complet, dont OpenTofu aura besoin, s'écrit : `team-g-service@pve!tofu=<value>`.

Si `pveum user token add` répond que le jeton `tofu` existe déjà et que personne n'a son secret : `pveum user token remove team-g-service@pve tofu`, puis relancer `add`. L'ancien secret cesse alors de fonctionner, et le bloc suivant repose tous les droits.

Puis les droits du jeton :

```bash
T='team-g-service@pve!tofu'
pveum acl modify /                             --tokens "$T" --roles PVEAuditor
pveum acl modify /storage/trueNAS-3            --tokens "$T" --roles PVEDatastoreUser
pveum acl modify /storage/local                --tokens "$T" --roles PVEDatastoreUser
pveum acl modify /sdn/zones/vlanzone/vlan35    --tokens "$T" --roles PVESDNUser
pveum acl modify /sdn/zones/vlanzone/vlan36    --tokens "$T" --roles PVESDNUser
pveum acl modify /sdn/zones/localnetwork/vmbr0 --tokens "$T" --roles PVESDNUser
for id in 2681 2682 2683 2684 2685 2686 2687; do
  pveum acl modify /vms/$id --tokens "$T" --roles PVEVMAdmin
done
echo "=== Droits du jeton tofu"; pveum acl list | grep 'pve!tofu '
echo "=== Test : machine d'une autre equipe (2607)"; pveum user permissions "$T" --path /vms/2607
```

Les guillemets simples autour de `team-g-service@pve!tofu` sont obligatoires : sans eux, Bash interprète le `!`.

Ce que chaque droit permet :
- **PVEAuditor sur `/` :** lire l'état du cluster, rien d'autre ;
- **PVEDatastoreUser sur `trueNAS-3` et `local` :** créer les disques et lire le template ;
- **PVESDNUser sur vlan35, vlan36 et vmbr0 :** brancher les conteneurs sur ces trois réseaux seulement (la zone `vlanzone` contient les VLAN de toutes les équipes, vlan10 à vlan89) ;
- **PVEVMAdmin sur `/vms/2681` à `/vms/2687` :** créer, démarrer, modifier, supprimer ces 7 conteneurs-là. Un droit peut être posé avant que le conteneur existe.

**Attendu :**
- **13 lignes** pour `team-g-service@pve!tofu` : `/` PVEAuditor, les 2 stockages en PVEDatastoreUser, les 3 réseaux en PVESDNUser, `/vms/2681` à `/vms/2687` en PVEVMAdmin ;
- sur `/vms/2607` (une machine de la Team H) : uniquement des droits de lecture (`VM.Audit`, `Datastore.Audit`, `Sys.Audit`...), **ni** `VM.PowerMgmt`, **ni** `VM.Allocate`, **ni** `VM.Config.*`. C'est la preuve que le jeton ne peut pas toucher aux machines des autres. Capture pour la doc.

---

## Étape 4 : la machine de gestion

On crée sa propre machine de gestion, `team-g-lxc-80`, avec un mot de passe qu'on choisit. On ne dépend ainsi d'aucune ancienne machine dont personne ne connaît le mot de passe (comme `team-g-ansible`, 2666).

### 4.1 Créer le conteneur

**Où :** Shell root de sc-pm-03. Le bloc ne crée rien si 2680 ou l'IP a été pris entre-temps.

```bash
IP_MGMT=192.168.118.103
S=trueNAS-3
if pvesh get /cluster/nextid --vmid 2680 >/dev/null 2>&1 && ! ping -c1 -W1 -q $IP_MGMT >/dev/null 2>&1; then
pct create 2680 local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst \
  --hostname team-g-lxc-80 --pool p-team-g \
  --unprivileged 1 --features nesting=1 \
  --cores 2 --memory 2048 --rootfs $S:16 \
  --net0 name=eth0,bridge=vmbr0,ip=$IP_MGMT/22,gw=192.168.119.254 \
  --nameserver "192.168.119.251 192.168.119.252" \
  --onboot 1 --start 1
else
  echo "STOP : 2680 ou $IP_MGMT est deja pris, rien n'a ete cree"
fi
pct status 2680
```

**Attendu :** des lignes `extracting archive...`, `Detected container architecture: amd64`, `Creating SSH host key...`, puis `status: running`. Compter une à deux minutes (le disque est sur le stockage réseau).

**Notez l'empreinte** de la ligne `ssh_host_ed25519_key ... SHA256:...` : elle servira à vérifier la première connexion depuis le PC (4.5). Faites une capture.

### 4.2 Entrer et choisir le mot de passe

```bash
pct enter 2680
passwd
```

L'invite devient `root@team-g-lxc-80:~#`. Tapez deux fois le mot de passe choisi (rien ne s'affiche) et rangez-le dans votre gestionnaire.

Puis vérifier que la machine sort sur Internet :

```bash
ip -br addr
ping -c 2 192.168.119.254
getent ahostsv4 archive.ubuntu.com | head -1
```

**Attendu :** `eth0 UP 192.168.118.103/22`, `2 received`, puis une adresse IPv4 suivie de `STREAM archive.ubuntu.com` (le DNS marche). `getent hosts` sans `ahostsv4` n'affiche que de l'IPv6 : c'est normal, la machine n'a pas d'IPv6 publique et apt passera par l'IPv4.

### 4.3 Installer OpenTofu et Ansible, puis corriger la langue

**A. Les outils.** **Où :** Gestion (`root@team-g-lxc-80:~#`). Plusieurs minutes.

```bash
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
apt update && apt -y full-upgrade
apt install -y curl git nano gnupg software-properties-common locales
curl --proto '=https' --tlsv1.2 -fsSL https://get.opentofu.org/install-opentofu.sh -o install-opentofu.sh
chmod +x install-opentofu.sh && ./install-opentofu.sh --install-method deb && rm install-opentofu.sh
add-apt-repository --yes --update ppa:ansible/ansible
apt install -y ansible
tofu version
```

La ligne `export` empêche apt de poser des questions : quand on colle plusieurs lignes d'un coup, une question avalerait les lignes suivantes comme si c'était la réponse.

**Attendu :** à la fin, `OpenTofu v1.x.x` (chez nous v1.13.13). Ansible est installé (ansible 14.5.0, ansible-core 2.21.5 chez nous), mais il ne démarrera qu'après le point B.

**B. La langue du conteneur.** `pct enter` transmet au conteneur la langue du serveur Proxmox (`LANG=en_US.UTF-8`). Le template Ubuntu ne contient que `C`, `C.utf8` et `POSIX`, et Ansible refuse alors de démarrer : `ERROR: Ansible could not initialize the preferred locale: unsupported locale setting`. On crée la langue reçue, et on met `C.UTF-8` par défaut pour les connexions SSH depuis Windows, qui ne transmettent aucune langue.

**Où :** Gestion.

```bash
echo "=== Variables de langue recues"; env | grep -E '^(LANG|LANGUAGE|LC_)' || echo "(aucune)"
echo "=== Locales presentes"; locale -a
for l in $(env | grep -E '^(LANG|LC_[A-Z]+)=' | cut -d= -f2 | sort -u); do
  case "$l" in C|C.UTF-8|C.utf8|POSIX) ;; *) locale-gen "$l" ;; esac
done
update-locale LANG=C.UTF-8
echo "=== Test"; ansible --version | head -1
```

**Attendu :** une ligne `en_US.UTF-8... done`, puis `ansible [core 2.x.x]`.

### 4.4 La clé SSH de la machine de gestion

OpenTofu copiera cette clé publique dans les 7 conteneurs, et Ansible s'en servira pour s'y connecter sans mot de passe.

```bash
ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519
ls ~/.ssh/
```

**Attendu :** `id_ed25519` (clé privée, ne quitte jamais cette machine, ne jamais l'afficher) et `id_ed25519.pub` (clé publique). Il n'y a rien à recopier : à l'étape 5, OpenTofu lit lui-même `/root/.ssh/id_ed25519.pub`.

### 4.5 Se connecter depuis son PC

On travaille ensuite depuis le terminal du PC, plus confortable que le Shell du navigateur. La connexion se fait par clé, sans mot de passe (exigence NFR-2).

**1. Où : PC (PowerShell).**

```powershell
if (!(Test-Path $env:USERPROFILE\.ssh\id_ed25519.pub)) { ssh-keygen -t ed25519 }
Get-Content $env:USERPROFILE\.ssh\id_ed25519.pub
```

Si le PC n'a pas encore de clé, `ssh-keygen` pose trois questions : Entrée à chaque fois, ou une phrase secrète pour protéger la clé en cas de vol du PC. Copiez la ligne affichée, qui commence par `ssh-ed25519`.

**2. Où : Gestion** (Shell du navigateur, invite `root@team-g-lxc-80:~#`, **pas** `root@sc-pm-03:~#` : sinon votre PC aurait un accès root au serveur Proxmox lui-même). Remplacer le texte entre guillemets simples par votre ligne, puis copier :

```bash
mkdir -p /root/.ssh && chmod 700 /root/.ssh
K='ssh-ed25519 AAAA...votre-cle... nom@pc'
grep -qxF "$K" /root/.ssh/authorized_keys 2>/dev/null || echo "$K" >> /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
ls -l /root/.ssh/
```

La ligne `grep` n'ajoute la clé que si elle n'y est pas déjà : on peut relancer le bloc sans doublon. Pour donner l'accès à un autre membre de l'équipe plus tard, on refait ce bloc avec sa clé publique.

**Attendu :** `authorized_keys` et `id_ed25519` en `-rw-------`, `id_ed25519.pub` en `-rw-r--r--`.

**3. Où : PC (PowerShell), VPN actif.**

```powershell
ssh root@192.168.118.103
```

À la première connexion, SSH affiche `ED25519 key fingerprint is SHA256:...` et demande `yes/no`. **Comparez avec l'empreinte notée en 4.1.** Identique : `yes`. Différente : `no`, et demandez à l'équipe.

**Attendu :** l'invite `root@team-g-lxc-80:~#` sans mot de passe. Puis, dans cette session :

```bash
echo $LANG; ansible --version | head -1
```

**Attendu :** `C.UTF-8` puis `ansible [core 2.x.x]`.

### 4.6 Quitter root

Le travail en root sur Proxmox est terminé (sauf cas de l'étape [Démonter ou recommencer](#démonter-ou-recommencer)).

1. Dans le Shell du navigateur : `exit`.
2. Interface Proxmox : en haut à droite `root@pam`, puis Logout (Abmelden).
3. Se reconnecter avec `team-g-service`, royaume « Proxmox VE authentication server ».
4. Vue des pools (Pool-Ansicht), pool `p-team-g` : `2680 (team-g-lxc-80)` y est, en marche.

Toute la suite se fait depuis le PC, en SSH sur Gestion.

---

## Étape 5 : OpenTofu crée les 7 conteneurs

### 5.1 Créer le projet

**Où :** Gestion. **Faire :** copier le bloc entier. Il crée `/root/task6-tofu` et ses 6 fichiers, avec nos valeurs déjà en place.

```bash
mkdir -p /root/task6-tofu && cd /root/task6-tofu
cat > providers.tf <<'EOF'
terraform {
  required_providers {
    proxmox = {
      source = "bpg/proxmox"
    }
  }
}
# Le jeton est lu dans la variable d'environnement PROXMOX_VE_API_TOKEN
provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = false
}
EOF
cat > variables.tf <<'EOF'
variable "proxmox_endpoint"  { type = string }
variable "container_storage" { type = string }
variable "ubuntu_template"   { type = string }
variable "public_ip"         { type = string }
variable "vlan_app"          { type = string }
variable "vlan_db"           { type = string }
variable "ssh_public_key"    { type = string }
variable "dns_servers" {
  type    = list(string)
  default = ["192.168.119.251", "192.168.119.252"]
}
EOF
cat > terraform.tfvars <<'EOF'
proxmox_endpoint  = "https://sc-pm-03.s-cloud.hof-university.de:8006/"
container_storage = "trueNAS-3"
ubuntu_template   = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
public_ip         = "192.168.118.104/22"
vlan_app          = "vlan35"
vlan_db           = "vlan36"
ssh_public_key    = "/root/.ssh/id_ed25519.pub"
EOF
cat > main.tf <<'EOF'
locals {
  pub = "vmbr0"
  app = var.vlan_app
  db  = var.vlan_db
  containers = {
    lb  = { vmid = 2681, node = "sc-pm-03", role = "lb", cores = 1, memory = 512, disk = 4,
            nics = [
              { bridge = local.pub, ip = var.public_ip,  gw = "192.168.119.254" },
              { bridge = local.app, ip = "10.35.0.1/24", gw = null },
              { bridge = local.db,  ip = "10.36.0.1/24", gw = null } ] }
    wp1 = { vmid = 2682, node = "sc-pm-03", role = "wp", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.app, ip = "10.35.0.11/24", gw = "10.35.0.1" },
                     { bridge = local.db,  ip = "10.36.0.11/24", gw = null } ] }
    wp2 = { vmid = 2683, node = "sc-pm-04", role = "wp", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.app, ip = "10.35.0.12/24", gw = "10.35.0.1" },
                     { bridge = local.db,  ip = "10.36.0.12/24", gw = null } ] }
    wp3 = { vmid = 2684, node = "sc-pm-05", role = "wp", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.app, ip = "10.35.0.13/24", gw = "10.35.0.1" },
                     { bridge = local.db,  ip = "10.36.0.13/24", gw = null } ] }
    db1 = { vmid = 2685, node = "sc-pm-03", role = "db", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.db, ip = "10.36.0.21/24", gw = "10.36.0.1" } ] }
    db2 = { vmid = 2686, node = "sc-pm-04", role = "db", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.db, ip = "10.36.0.22/24", gw = "10.36.0.1" } ] }
    db3 = { vmid = 2687, node = "sc-pm-05", role = "db", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.db, ip = "10.36.0.23/24", gw = "10.36.0.1" } ] }
  }
}
resource "proxmox_virtual_environment_container" "ct" {
  for_each      = local.containers
  node_name     = each.value.node
  vm_id         = each.value.vmid
  pool_id       = "p-team-g"
  description   = "Quincaillerie - ${each.value.role}"
  tags          = sort(["team-g", "task6", each.value.role])
  unprivileged  = true
  started       = true
  start_on_boot = true
  features { nesting = true }
  cpu      { cores = each.value.cores }
  memory   { dedicated = each.value.memory }
  disk {
    datastore_id = var.container_storage
    size         = each.value.disk
  }
  operating_system {
    template_file_id = var.ubuntu_template
    type             = "ubuntu"
  }
  initialization {
    hostname = format("team-g-lxc-%02d", each.value.vmid - 2600)
    dns { servers = var.dns_servers }
    dynamic "ip_config" {
      for_each = each.value.nics
      content {
        ipv4 {
          address = ip_config.value.ip
          gateway = ip_config.value.gw
        }
      }
    }
    user_account { keys = [trimspace(file(var.ssh_public_key))] }
  }
  dynamic "network_interface" {
    for_each = each.value.nics
    content {
      name   = "eth${network_interface.key}"
      bridge = network_interface.value.bridge
    }
  }
}
EOF
cat > outputs.tf <<'EOF'
output "containers" {
  value = { for k, ct in proxmox_virtual_environment_container.ct :
    k => { vmid = ct.vm_id, node = ct.node_name } }
}
EOF
cat > .gitignore <<'EOF'
.terraform/
*.tfstate
*.tfstate.*
*.tfvars
*.plan
EOF
ls -A && cat terraform.tfvars
```

Quelques choix du code :
- **`insecure = false` :** le certificat de Proxmox (`sc-pm-03.s-cloud.hof-university.de`, émis par GEANT TLS RSA 1, valable jusqu'au 29/04/2027) est un vrai certificat public. OpenTofu vérifie donc à qui il envoie le jeton. L'étape 5.2 le confirme.
- **`tags = sort([...])` :** Proxmox range les tags par ordre alphabétique. Sans `sort`, `tofu plan` verrait une différence à chaque passage.
- **Le nom se calcule tout seul :** `vmid - 2600`, donc 2681 donne `team-g-lxc-81`.
- **Le jeton n'est dans aucun fichier :** le fournisseur le lit dans la variable d'environnement `PROXMOX_VE_API_TOKEN`.

**Attendu :** `.gitignore main.tf outputs.tf providers.tf terraform.tfvars variables.tf`, puis le contenu de `terraform.tfvars` avec nos valeurs.

### 5.2 Donner le jeton et contrôler les droits

Le jeton n'est jamais écrit dans un fichier : on le colle à chaque nouvelle session SSH.

**A. Le jeton.** **Où :** Gestion. **Faire :** copier **cette ligne seule**, Entrée, puis coller le jeton complet (`team-g-service@pve!tofu=...`) quand `Jeton :` apparaît. Rien ne s'affiche, c'est normal. La question revient tant que la réponse est vide.

```bash
cd /root/task6-tofu
unset PROXMOX_VE_API_TOKEN; until [ -n "$PROXMOX_VE_API_TOKEN" ]; do read -rsp "Jeton : " PROXMOX_VE_API_TOKEN; echo; done; export PROXMOX_VE_API_TOKEN
```

Ne remplacez **pas** le texte `"Jeton : "` par le jeton : Bash interpréterait le `!` et répondrait `event not found` (le jeton serait alors affiché à l'écran).

Puis vérifier le format (sans afficher le jeton) et la connexion :

```bash
re='^team-g-service@pve!tofu=[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
[[ $PROXMOX_VE_API_TOKEN =~ $re ]] && echo "format OK" || echo "format INCORRECT (longueur ${#PROXMOX_VE_API_TOKEN})"
API="$(grep endpoint terraform.tfvars | cut -d'"' -f2)api2/json"; H="Authorization: PVEAPIToken=$PROXMOX_VE_API_TOKEN"
curl -s -o /dev/null -w 'HTTP %{http_code}\n' -H "$H" "$API/version"
```

**Attendu :** `format OK` puis `HTTP 200`. Ce `curl` n'a pas l'option `-k` : `HTTP 200` prouve à la fois que le jeton est accepté et que le certificat de Proxmox est valide (d'où `insecure = false`). `HTTP 401` : jeton faux. `HTTP 000` : problème de réseau ou de certificat.

**B. Les numéros et les droits, vus par l'API.** **Où :** Gestion, même session (les variables `API` et `H` sont en mémoire).

```bash
echo "=== Numeros libres"
for id in 2681 2682 2683 2684 2685 2686 2687; do
  r=$(curl -s -H "$H" "$API/cluster/nextid?vmid=$id")
  case "$r" in *"\"$id\""*) echo "$id libre";; *exist*) echo "$id PRIS";; *) echo "$id ? reponse : $r";; esac
done
echo "=== Droits du jeton"
droits() { curl -s -H "$H" "$API/access/permissions?path=$1" | python3 -c '
import sys, json
try:
    d = json.load(sys.stdin)["data"]
except Exception:
    print("(pas de reponse)"); sys.exit()
s = d.get(sys.argv[1], {})
K = ["VM.Allocate","VM.PowerMgmt","VM.Config.Network","VM.Config.Disk","VM.Audit","Datastore.AllocateSpace","Datastore.Audit","SDN.Use","SDN.Audit"]
print(" ".join(k for k in K if s.get(k)) or "(aucun)")' "$1"; }
for p in /vms/2681 /vms/2687 /storage/trueNAS-3 /storage/local /sdn/zones/vlanzone/vlan35 /sdn/zones/vlanzone/vlan36 /sdn/zones/localnetwork/vmbr0 /pool/p-team-g /vms/2680 /vms/2607; do
  printf '%-30s ' "$p"; droits "$p"
done
```

**Attendu :**

| Ligne | Résultat |
|---|---|
| Numéros | 7 lignes `libre` |
| `/vms/2681`, `/vms/2687` | `VM.Allocate VM.PowerMgmt VM.Config.Network VM.Config.Disk VM.Audit` |
| `/storage/trueNAS-3`, `/storage/local` | `Datastore.AllocateSpace Datastore.Audit` |
| les trois réseaux | `SDN.Use SDN.Audit` |
| `/pool/p-team-g`, `/vms/2680`, `/vms/2607` | `VM.Audit Datastore.Audit SDN.Audit` (lecture seule) |

Des « PRIS » partout avec des `JSONDecodeError` veulent dire que le jeton n'est pas en mémoire : refaire le point A.

### 5.3 Créer les conteneurs

**Où :** Gestion, dans `/root/task6-tofu`.

```bash
cd /root/task6-tofu
tofu init
tofu validate
tofu plan -out task6.plan
tofu show -no-color task6.plan | grep -E '# proxmox|vm_id|node_name|hostname|address|bridge|pool_id|Plan:'
```

`tofu plan` ne touche à rien : il calcule ce qu'OpenTofu ferait et l'enregistre dans `task6.plan`. La dernière ligne en fait un résumé lisible.

**Attendu :**
- `tofu init` : `Installed bpg/proxmox v0.127.0 (signed...)` (la version peut être plus récente) ;
- `Success! The configuration is valid.` ;
- `Plan: 7 to add, 0 to change, 0 to destroy.` ;
- dans le résumé : les numéros 2681 à 2687, les noms `team-g-lxc-81` à `87`, les serveurs et adresses du tableau du début, `pool_id = "p-team-g"`.

**Relisez le plan avant d'appliquer.** S'il annonce un `destroy`, ou un autre nombre que 7, ne lancez rien et cherchez pourquoi. Puis :

```bash
tofu apply task6.plan
tofu output containers
```

**Attendu :** `Apply complete! Resources: 7 added, 0 changed, 0 destroyed.` (quelques minutes), puis les 7 conteneurs : lb, wp1 et db1 sur sc-pm-03 ; wp2 et db2 sur sc-pm-04 ; wp3 et db3 sur sc-pm-05. sc-pm-03 n'est que le point d'entrée de l'API : une seule requête peut créer un conteneur sur n'importe quel serveur du cluster.

Dans l'interface Proxmox (compte `team-g-service`), vue des pools : 2681 à 2687 en marche dans `p-team-g`, avec leurs tags. Capture.

### 5.4 Vérifier le réseau des conteneurs

Le load balancer est sur le réseau public ; les autres ne sont que dans les VLAN, on les joint donc en rebondissant par lui (`-J`).

**Où :** Gestion.

```bash
IP_LB=192.168.118.104
ping -c 2 $IP_LB
ssh -o StrictHostKeyChecking=accept-new root@$IP_LB 'hostname; ip -br addr'
for ip in 10.35.0.11 10.35.0.12 10.35.0.13 10.36.0.21 10.36.0.22 10.36.0.23; do
  ssh -o StrictHostKeyChecking=accept-new -J root@$IP_LB root@$ip "hostname; ip -br addr | grep eth"
done
```

**Attendu :** aucun mot de passe demandé ; `team-g-lxc-81` avec `eth0` 192.168.118.104/22, `eth1` 10.35.0.1/24, `eth2` 10.36.0.1/24 ; puis `team-g-lxc-82` à `87` avec les adresses du tableau du début, toutes `UP`. Ceux de sc-pm-04 et sc-pm-05 répondent aussi : les VLAN relient bien les 3 serveurs. Les conteneurs internes ne sortent pas encore sur Internet, c'est l'étape 7.

---

## Étape 6 : préparer Ansible

OpenTofu a créé les conteneurs ; Ansible installe maintenant les logiciels dedans. Tout se passe dans Gestion, dans un second dossier.

### 6.1 Créer le projet Ansible

**Où :** Gestion.

```bash
mkdir -p /root/task6-ansible/{group_vars/all,templates,files} && cd /root/task6-ansible
cat > ansible.cfg <<'EOF'
[defaults]
inventory = ./inventory.ini
interpreter_python = auto_silent
vault_password_file = /root/.vault_pass
[ssh_connection]
ssh_args = -o StrictHostKeyChecking=accept-new
EOF
cat > inventory.ini <<'EOF'
[lb]
team-g-lxc-81 ansible_host=192.168.118.104
[wp]
team-g-lxc-82 ansible_host=10.35.0.11 galera_local=10.36.0.21
team-g-lxc-83 ansible_host=10.35.0.12 galera_local=10.36.0.22
team-g-lxc-84 ansible_host=10.35.0.13 galera_local=10.36.0.23
[db]
team-g-lxc-85 ansible_host=10.36.0.21
team-g-lxc-86 ansible_host=10.36.0.22
team-g-lxc-87 ansible_host=10.36.0.23
[internal:children]
wp
db
[all:vars]
ansible_user=root
[internal:vars]
ansible_ssh_common_args='-o ProxyJump=root@192.168.118.104 -o StrictHostKeyChecking=accept-new'
EOF
cat > group_vars/all/main.yml <<'EOF'
lb_public_ip: 192.168.118.104
mgmt_ip: 192.168.118.103
EOF
ls -R && cat inventory.ini group_vars/all/main.yml
```

L'inventaire en bref :
- `lb` : le load balancer, joint directement ;
- `wp` : les 3 WordPress, chacun avec `galera_local`, l'adresse de la base Galera du **même serveur physique** ;
- `db` : les 3 nœuds Galera ;
- `internal` : `wp` + `db`, joints par rebond SSH sur le load balancer (`ProxyJump`).

**Attendu :** les fichiers et les dossiers `files`, `group_vars/all`, `templates`, puis l'inventaire et les deux IP.

### 6.2 Le coffre à secrets

Trois secrets sont rangés dans un fichier chiffré, le coffre (`group_vars/all/vault.yml`) : le mot de passe de la base, celui de l'administrateur WordPress, et les 8 clés de sécurité de WordPress. Le coffre est fermé par un mot de passe que vous choisissez, rangé dans `/root/.vault_pass` (lisible par root seulement) et dans votre gestionnaire de mots de passe.

**A. Choisir le mot de passe du coffre.** Copier **cette ligne seule**, puis taper ou coller le mot de passe quand `Mot de passe du coffre :` apparaît. Rangez-le d'abord dans votre gestionnaire : sans lui, le coffre est perdu si la machine de gestion l'est.

```bash
p=; until [ -n "$p" ]; do read -rsp "Mot de passe du coffre : " p; echo; done; printf '%s\n' "$p" > /root/.vault_pass; chmod 600 /root/.vault_pass; unset p; ls -l /root/.vault_pass
```

**Attendu :** `-rw------- 1 root root ... /root/.vault_pass`.

**B. Créer et chiffrer le coffre.**

```bash
cd /root/task6-ansible
curl -s https://api.wordpress.org/secret-key/1.1/salt/ | sed 's/^/  /' > /tmp/salts.txt
echo "Cles WordPress telechargees : $(grep -c 'define(' /tmp/salts.txt) (attendu 8)"
printf 'vault_db_password: "%s"\nvault_wp_admin_password: "%s"\nvault_wp_salts: !unsafe |\n' "$(openssl rand -hex 16)" "$(openssl rand -hex 12)" > group_vars/all/vault.yml
cat /tmp/salts.txt >> group_vars/all/vault.yml && rm /tmp/salts.txt
ansible-vault encrypt group_vars/all/vault.yml
```

- `curl` télécharge 8 clés générées au hasard par le service officiel de WordPress ;
- `printf` tire les deux mots de passe au hasard (`openssl rand`) ;
- `!unsafe` empêche Ansible de lire les clés WordPress comme du modèle Jinja2 : elles contiennent parfois `{{` ou `{%`, et l'étape 9 échouerait environ une fois sur six ;
- `ansible-vault encrypt` chiffre aussitôt le fichier.

**Attendu :** `Cles WordPress telechargees : 8 (attendu 8)` puis `Encryption successful`.

**C. Vérifier le coffre sans afficher les secrets.**

```bash
head -1 group_vars/all/vault.yml
ansible-vault view group_vars/all/vault.yml | grep -oE '^[a-z_]+:'
echo "Lignes define : $(ansible-vault view group_vars/all/vault.yml | grep -c 'define(')"
```

**Attendu :** `$ANSIBLE_VAULT;1.1;AES256` (le fichier est chiffré sur le disque), les trois noms `vault_db_password:`, `vault_wp_admin_password:`, `vault_wp_salts:`, puis `Lignes define : 8`.

Si vous avez récupéré un `vault.yml` existant (par exemple depuis le dépôt), il est chiffré avec le mot de passe de l'équipe : mettez ce mot de passe dans `/root/.vault_pass` (point A) au lieu d'en créer un nouveau, et sautez le point B.

### 6.3 Tester la connexion aux 7 conteneurs

```bash
ansible-inventory --graph
ansible all -m ping
```

**Attendu :** l'arbre `@lb` (81) et `@internal` qui contient `@wp` (82 à 84) et `@db` (85 à 87), puis 7 réponses `SUCCESS` avec `"ping": "pong"`.

---

## Étape 7 : passerelle Internet sur le load balancer

Les conteneurs des VLAN n'ont qu'une adresse privée : sans passerelle, pas d'`apt install`. Le load balancer devient leur passerelle et fait le NAT : leurs paquets sortent avec son IP publique. Son pare-feu laisse sortir les VLAN vers Internet, laisse revenir les réponses, et ne laisse rien entrer d'autre (ni du réseau public vers les VLAN, ni d'un VLAN à l'autre à travers lui).

**Où :** Gestion, dans `/root/task6-ansible`.

```bash
cd /root/task6-ansible
cat > files/nftables.conf <<'EOF'
#!/usr/sbin/nft -f
flush ruleset
table inet filter {
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    iifname { "eth1", "eth2" } oifname "eth0" accept
  }
}
table ip nat {
  chain postrouting {
    type nat hook postrouting priority 100;
    oifname "eth0" ip saddr { 10.35.0.0/24, 10.36.0.0/24 } masquerade
  }
}
EOF
cat > 01-gateway.yml <<'EOF'
- name: Load balancer as NAT gateway for both VLANs
  hosts: lb
  tasks:
    - name: Enable IPv4 forwarding
      ansible.posix.sysctl:
        name: net.ipv4.ip_forward
        value: "1"
        sysctl_file: /etc/sysctl.d/99-forward.conf
        reload: true
    - name: Install nftables and curl
      ansible.builtin.apt:
        name: [nftables, curl]
        update_cache: true
    - name: NAT rules
      ansible.builtin.copy:
        src: files/nftables.conf
        dest: /etc/nftables.conf
        mode: "0644"
      notify: Reload nftables
    - name: Enable nftables
      ansible.builtin.systemd:
        name: nftables
        enabled: true
        state: started
  handlers:
    - name: Reload nftables
      ansible.builtin.systemd:
        name: nftables
        state: restarted
EOF
ansible-playbook 01-gateway.yml
```

`curl` est installé ici parce que le template Ubuntu ne le contient pas, et que les tests des étapes 9 à 11 le lancent depuis le load balancer.

**Attendu :** `PLAY RECAP` avec `team-g-lxc-81 : ... failed=0`.

**Vérifier que les conteneurs internes sortent :**

```bash
ansible internal -a "ping -c 1 -W 2 1.1.1.1"
ansible internal -m ansible.builtin.apt -a "update_cache=true"
```

**Attendu :** 6 réponses avec `1 received`, puis 6 `CHANGED` avec `"cache_updated": true`. C'est apt qui compte : si un jour le ping vers l'extérieur était bloqué mais qu'apt marche, on peut continuer.

---

## Étape 8 : cluster Galera

### 8.1 Installer MariaDB et Galera sur les 3 nœuds

**Où :** Gestion, dans `/root/task6-ansible`.

```bash
cd /root/task6-ansible
cat > templates/60-galera.cnf.j2 <<'EOF'
[galera]
wsrep_on                 = ON
wsrep_provider           = /usr/lib/galera/libgalera_smm.so
wsrep_cluster_name       = team-g-galera
wsrep_cluster_address    = gcomm://{{ groups['db'] | map('extract', hostvars, 'ansible_host') | join(',') }}
wsrep_node_address       = {{ ansible_host }}
wsrep_node_name          = {{ inventory_hostname }}
wsrep_sst_method         = rsync
binlog_format            = row
default_storage_engine   = InnoDB
innodb_autoinc_lock_mode = 2
bind-address             = {{ ansible_host }}
EOF
cat > 02-galera.yml <<'EOF'
- name: Install and configure MariaDB Galera
  hosts: db
  tasks:
    - name: Packages
      ansible.builtin.apt:
        name: [mariadb-server, galera-4, rsync, python3-pymysql]
        update_cache: true
    - name: Galera configuration
      ansible.builtin.template:
        src: templates/60-galera.cnf.j2
        dest: /etc/mysql/mariadb.conf.d/60-galera.cnf
        mode: "0644"
EOF
ansible-playbook 02-galera.yml
ansible db -a "grep -E 'gcomm|node_address' /etc/mysql/mariadb.conf.d/60-galera.cnf"
```

La configuration en bref : `wsrep_cluster_address` est la liste des membres (calculée depuis le groupe `db`) ; `wsrep_sst_method = rsync` est la façon dont un nœud qui arrive copie toutes les données d'un autre ; `binlog_format`, `default_storage_engine` et `innodb_autoinc_lock_mode` sont exigés par Galera ; `bind-address` fait écouter MariaDB uniquement sur son adresse du VLAN36.

**Attendu :** `failed=0` pour `team-g-lxc-85`, `86` et `87`, puis sur chacun la même ligne `gcomm://10.36.0.21,10.36.0.22,10.36.0.23` et sa propre `wsrep_node_address`. Le cluster n'est pas encore démarré.

### 8.2 Démarrer le cluster (une seule fois, dans cet ordre)

Au tout premier démarrage, chaque nœud cherche un cluster à rejoindre, et il n'y en a pas encore. On arrête donc MariaDB partout, on démarre **un seul** nœud en fondateur avec `galera_new_cluster`, puis les deux autres **l'un après l'autre** (`-f 1`) : chacun rejoint le cluster et copie les données du premier.

**Où :** Gestion. **Faire : coller les commandes une par une**, et lire le résultat de chacune avant la suivante.

```bash
ansible db -m ansible.builtin.systemd -a "name=mariadb state=stopped"
```
Attendu : 3 `CHANGED`.

```bash
ansible team-g-lxc-85 -a "galera_new_cluster"
```
Attendu : `team-g-lxc-85 | CHANGED | rc=0`, sans autre texte.

```bash
ansible team-g-lxc-86,team-g-lxc-87 -f 1 -m ansible.builtin.systemd -a "name=mariadb state=started"
```
Attendu : 2 `CHANGED`, 10 à 30 secondes par nœud (le temps de la copie). Cette commande doit tenir sur **une seule ligne**.

```bash
ansible db -a "mysql -Nse \"SHOW STATUS LIKE 'wsrep_cluster_size'\""
ansible db -a "mysql -Nse \"SHOW STATUS WHERE Variable_name IN ('wsrep_local_state_comment','wsrep_incoming_addresses')\""
ansible db -a "ss -ltn '( sport = :3306 or sport = :4567 )'"
```

**Attendu :**
- `wsrep_cluster_size 3` sur les 3 nœuds ;
- `wsrep_local_state_comment Synced` sur les 3. `wsrep_incoming_addresses` peut afficher `10.36.0.21:0,...` avec le port 0 : c'est un simple affichage, le port réel est vérifié par la ligne suivante ;
- sur chaque nœud, une ligne `LISTEN` sur `10.36.0.2x:3306` (MariaDB, sur son adresse VLAN36 seulement) et une sur `0.0.0.0:4567` (Galera).

**`galera_new_cluster` ne doit plus jamais être relancé tant que le cluster tourne** : le nœud fonderait un second cluster séparé, et les données divergeraient. Si une commande échoue ou reste bloquée, s'arrêter et diagnostiquer avant de relancer quoi que ce soit.

### 8.3 Créer la base WordPress

On crée la base et l'utilisateur sur **un seul** nœud ; Galera les recopie sur les deux autres.

```bash
cat > 03-db-users.yml <<'EOF'
- name: WordPress database and user (replicated by Galera)
  hosts: team-g-lxc-85
  tasks:
    - name: Database
      community.mysql.mysql_db:
        name: wordpress
        login_unix_socket: /run/mysqld/mysqld.sock
    - name: User allowed only from VLAN36
      community.mysql.mysql_user:
        name: wordpress
        host: "10.36.0.%"
        password: "{{ vault_db_password }}"
        priv: "wordpress.*:ALL"
        login_unix_socket: /run/mysqld/mysqld.sock
EOF
ansible-playbook 03-db-users.yml
ansible db -a "mysql -Nse 'SHOW DATABASES'"
ansible db -a "mysql -Nse \"SELECT user, host FROM mysql.user WHERE user='wordpress'\""
```

- `login_unix_socket` : Ansible se connecte en local, comme root, par le socket : pas de mot de passe root MariaDB ;
- `host: "10.36.0.%"` : l'utilisateur `wordpress` n'est accepté que depuis le VLAN36 ;
- `priv: "wordpress.*:ALL"` : tous les droits sur sa base, aucun ailleurs.

**Attendu :**
- `failed=0` pour `team-g-lxc-85`. Des avertissements `DEPRECATION WARNING` sur `community.mysql` et MariaDB s'affichent : ils sont sans effet aujourd'hui (voir [Limites connues](#limites-connues)) ;
- `wordpress` dans la liste des bases **des 3 nœuds**, et `wordpress 10.36.0.%` dans `mysql.user` des 3 nœuds, alors qu'ils n'ont été créés que sur 85 : c'est la preuve que Galera réplique.

---

## Étape 9 : WordPress sur les 3 serveurs web

Le playbook installe Apache et PHP, télécharge WordPress, dépose un `wp-config.php` identique partout sauf `DB_HOST` (chaque WordPress parle à la base de son serveur), installe WP-CLI, puis installe WordPress (tables et compte admin) **une seule fois**, depuis WordPress 1. La base étant partagée par Galera, les deux autres voient tout de suite le site installé.

**Où :** Gestion, dans `/root/task6-ansible`.

```bash
cd /root/task6-ansible
cat > templates/wp-config.php.j2 <<'EOF'
<?php
define('DB_NAME', 'wordpress');
define('DB_USER', 'wordpress');
define('DB_PASSWORD', '{{ vault_db_password }}');
define('DB_HOST', '{{ galera_local }}');
define('DB_CHARSET', 'utf8mb4');
define('DB_COLLATE', '');
{{ vault_wp_salts }}
$table_prefix = 'wp_';
define('WP_HOME', 'https://{{ lb_public_ip }}');
define('WP_SITEURL', 'https://{{ lb_public_ip }}');
if (($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https') {
$_SERVER['HTTPS'] = 'on'; }
define('WP_DEBUG', false);
if (!defined('ABSPATH')) { define('ABSPATH', __DIR__ . '/'); }
require_once ABSPATH . 'wp-settings.php';
EOF
cat > templates/site.conf.j2 <<'EOF'
<VirtualHost *:80>
    DocumentRoot /var/www/wordpress
    <Directory /var/www/wordpress>
        AllowOverride All
        Require all granted
    </Directory>
</VirtualHost>
EOF
cat > 04-wordpress.yml <<'EOF'
- name: WordPress workers
  hosts: wp
  tasks:
    - name: Apache and PHP
      ansible.builtin.apt:
        name: [apache2, libapache2-mod-php, php-mysql, php-curl, php-gd, php-mbstring, php-xml, php-zip]
        update_cache: true
    - name: Download and unpack WordPress
      ansible.builtin.unarchive:
        src: https://wordpress.org/latest.tar.gz
        dest: /var/www
        remote_src: true
        creates: /var/www/wordpress/wp-settings.php
    - name: wp-config.php (same keys on every worker)
      ansible.builtin.template:
        src: templates/wp-config.php.j2
        dest: /var/www/wordpress/wp-config.php
        owner: www-data
        mode: "0640"
    - name: Ownership
      ansible.builtin.file:
        path: /var/www/wordpress
        owner: www-data
        group: www-data
        recurse: true
    - name: Apache site
      ansible.builtin.template:
        src: templates/site.conf.j2
        dest: /etc/apache2/sites-available/000-default.conf
        mode: "0644"
      notify: Restart apache
    - name: WP-CLI
      ansible.builtin.get_url:
        url: https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar
        dest: /usr/local/bin/wp
        mode: "0755"
    - name: Install WordPress once (worker 1 only)
      ansible.builtin.shell: >
        wp core is-installed --path=/var/www/wordpress --allow-root ||
        wp core install --path=/var/www/wordpress --allow-root
        --url=https://{{ lb_public_ip }} --title=Quincaillerie
        --admin_user=admin --admin_password='{{ vault_wp_admin_password }}'
        --admin_email=admin@quincaillerie.invalid --skip-email
      when: inventory_hostname == groups['wp'][0]
      no_log: true
      register: wp_install
      changed_when: wp_install.stdout | length > 0
  handlers:
    - name: Restart apache
      ansible.builtin.systemd:
        name: apache2
        state: restarted
EOF
ansible-playbook 04-wordpress.yml
```

Trois détails de la dernière tâche :
- **`no_log: true` :** la commande contient le mot de passe admin en clair ; sans `no_log`, Ansible l'afficherait à l'écran en cas d'erreur. Contrepartie : en cas d'échec, le message est masqué (`output has been hidden`), et il faut relancer `wp core install ...` à la main sur `team-g-lxc-82` pour voir la cause ;
- **`changed_when` :** si WordPress est déjà installé, seul `wp core is-installed` tourne et n'affiche rien, donc la tâche répond `ok` ; une vraie installation affiche `Success: ...` et répond `changed` ;
- **`X-Forwarded-Proto` dans `wp-config.php` :** HAProxy reçoit le HTTPS et parle en HTTP aux serveurs web ; cet en-tête dit à WordPress que le visiteur est en HTTPS, ce qui évite les boucles de redirection.

**Attendu :** `failed=0` pour 82, 83 et 84 (2 à 3 minutes). Sur 83 et 84, la dernière tâche affiche `skipping` : c'est voulu.

**Tests :**

```bash
for ip in 10.35.0.11 10.35.0.12 10.35.0.13; do
  ansible lb -a "curl -s -o /dev/null -w '%{http_code}' -H 'X-Forwarded-Proto: https' http://$ip/wp-login.php"
done
ansible wp -a "grep DB_HOST /var/www/wordpress/wp-config.php"
ansible db -a "mysql -Nse \"SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='wordpress'\""
```

**Attendu :**
- trois fois `200`. L'en-tête `X-Forwarded-Proto: https` est nécessaire : sans lui, WordPress redirige vers HTTPS et répond `302` ;
- `DB_HOST` vaut `10.36.0.21` sur 82, `10.36.0.22` sur 83, `10.36.0.23` sur 84 ;
- `12` tables sur les 3 nœuds Galera : WordPress les a créées une fois, Galera les a recopiées.

---

## Étape 10 : HAProxy et HTTPS

### 10.1 Configuration

HAProxy, sur le load balancer :
- chiffre en HTTPS avec un certificat auto-signé, et renvoie le HTTP vers le HTTPS ;
- répartit les visites entre les 3 WordPress, à tour de rôle (`wp_all`, `roundrobin`) ;
- envoie l'administration et les images vers WordPress 1, avec 83 et 84 en secours (`wp_admin`) ;
- contrôle chaque serveur toutes les 2 secondes et arrête de lui envoyer des visiteurs s'il ne répond plus ;
- affiche une page de statistiques sur le port 8404, ouverte à la seule machine de gestion.

Les contrôles de santé envoient une requête complète (HTTP/1.1, avec le nom du site et `X-Forwarded-Proto: https`) et n'acceptent que `200`. Un contrôle minimal (`option httpchk GET /wp-login.php`, en HTTP/1.0 sans nom de site) ne suffit pas : WordPress écrit alors un avertissement PHP à chaque contrôle (`Undefined array key "HTTP_HOST"`), soit environ 0,5 Mo par heure dans `error.log` de chaque serveur web, et la page répond `302` au lieu de `200`.

**Où :** Gestion, dans `/root/task6-ansible`.

```bash
cd /root/task6-ansible
cat > templates/haproxy.cfg.j2 <<'EOF'
global
    log /dev/log local0
    maxconn 2048
defaults
    mode http
    log global
    option httplog
    option forwardfor
    timeout connect 5s
    timeout client 30s
    timeout server 30s
frontend web
    bind :80
    bind :443 ssl crt /etc/haproxy/site.pem
    http-request redirect scheme https unless { ssl_fc }
    http-request set-header X-Forwarded-Proto https
    acl is_admin path_beg /wp-admin /wp-login.php
    acl is_upload path_beg /wp-content/uploads
    use_backend wp_admin if is_admin || is_upload
    default_backend wp_all
backend wp_all
    balance roundrobin
    option httpchk
    http-check send meth GET uri /wp-login.php ver HTTP/1.1 hdr Host {{ lb_public_ip }} hdr X-Forwarded-Proto https
    http-check expect status 200
{% for h in groups['wp'] %}
    server {{ h }} {{ hostvars[h].ansible_host }}:80 check
{% endfor %}
backend wp_admin
    option httpchk
    http-check send meth GET uri /wp-login.php ver HTTP/1.1 hdr Host {{ lb_public_ip }} hdr X-Forwarded-Proto https
    http-check expect status 200
{% for h in groups['wp'] %}
    server {{ h }} {{ hostvars[h].ansible_host }}:80 check{{ '' if loop.first else ' backup' }}
{% endfor %}
listen stats
    bind :8404
    stats enable
    stats uri /
    acl from_mgmt src {{ mgmt_ip }}
    http-request deny unless from_mgmt
EOF
cat > 05-haproxy.yml <<'EOF'
- name: HAProxy with HTTPS
  hosts: lb
  tasks:
    - name: Install HAProxy
      ansible.builtin.apt:
        name: haproxy
        update_cache: true
    - name: Self-signed certificate
      ansible.builtin.shell: >
        openssl req -x509 -newkey rsa:2048 -nodes -days 365
        -subj "/CN={{ lb_public_ip }}"
        -keyout /etc/haproxy/site.key -out /etc/haproxy/site.crt &&
        cat /etc/haproxy/site.key /etc/haproxy/site.crt > /etc/haproxy/site.pem &&
        chmod 600 /etc/haproxy/site.pem /etc/haproxy/site.key
      args:
        creates: /etc/haproxy/site.pem
    - name: Configuration
      ansible.builtin.template:
        src: templates/haproxy.cfg.j2
        dest: /etc/haproxy/haproxy.cfg
        mode: "0644"
        validate: haproxy -c -f %s
      notify: Restart haproxy
  handlers:
    - name: Restart haproxy
      ansible.builtin.systemd:
        name: haproxy
        state: restarted
EOF
ansible-playbook 05-haproxy.yml
```

- `creates:` : le certificat n'est fabriqué qu'une fois, un nouveau passage ne le remplace pas ;
- `validate:` : HAProxy vérifie la configuration **avant** qu'elle remplace l'ancienne ; une erreur de syntaxe ne peut pas couper le site.

**Attendu :** `failed=0` pour `team-g-lxc-81`, avec les tâches d'installation, de certificat et de configuration à `changed`, puis le handler `Restart haproxy`.

### 10.2 Tests depuis la machine de gestion

La machine de gestion est sur le réseau public, comme un visiteur.

```bash
IP_LB=$(grep lb_public_ip group_vars/all/main.yml | awk '{print $2}')
for i in 1 2 3 4 5 6; do curl -sk -o /dev/null -w '%{http_code}\n' https://$IP_LB/; done
curl -s http://$IP_LB:8404/ | grep -o 'team-g-lxc-8[2-4]' | sort -u
curl -s -o /dev/null -w '%{http_code} -> %{redirect_url}\n' http://$IP_LB/
curl -s "http://$IP_LB:8404/;csv" | cut -d, -f1,2,18 | grep -v -E 'FRONTEND|stats'
```

**Attendu :**
- six fois `200` (`-k` parce que le certificat est auto-signé) ;
- `team-g-lxc-82`, `83` et `84` sur la page de statistiques ;
- `302 -> https://192.168.118.104/` : le HTTP est renvoyé vers le HTTPS ;
- les 3 serveurs `UP` dans `wp_all` et dans `wp_admin`.

### 10.3 Contrôler que les contrôles de santé ne salissent pas les journaux

```bash
ansible team-g-lxc-83 -a "tail -n 2 /var/log/apache2/other_vhosts_access.log"
ansible wp -m ansible.builtin.shell -a 'a=$(wc -l < /var/log/apache2/error.log); sleep 10; b=$(wc -l < /var/log/apache2/error.log); echo "$((b-a)) nouvelles lignes en 10 s"'
```

Le site Apache n'a pas de `CustomLog` propre : Ubuntu écrit son journal dans `other_vhosts_access.log` (et `access.log` reste vide). La seconde commande dure 10 secondes.

**Attendu :** des lignes `"GET /wp-login.php HTTP/1.1" 200` venant de `10.35.0.1`, puis `0 nouvelles lignes en 10 s` sur les 3 serveurs.

### 10.4 Le site dans le navigateur

1. Sur le PC (VPN actif hors campus) : **https://192.168.118.104**. Le navigateur prévient (« Nicht sicher ») parce que le certificat est auto-signé : Paramètres avancés, puis Continuer. Le site **Quincaillerie** s'affiche.
2. Administration : **https://192.168.118.104/wp-admin**, utilisateur `admin`. Le mot de passe se lit dans le coffre, sur Gestion, **pour vous seul** :
   ```bash
   ansible-vault view group_vars/all/vault.yml | grep vault_wp_admin_password
   clear
   ```
   Copiez-le dans votre gestionnaire, et ne faites pas de capture tant qu'il est à l'écran.
3. Captures pour la doc : la page d'accueil avec la barre d'adresse, et le tableau de bord de wp-admin (recadrer les favoris).

---

## Étape 11 : tests de panne et preuves

Chaque test donne une preuve pour la documentation (sortie texte ou capture). On arrête **nos** conteneurs, jamais un serveur Proxmox partagé : la panne d'un serveur se simule en arrêtant les conteneurs qu'il porte.

**Pas de root ici.** Les arrêts et redémarrages se font dans l'interface Proxmox avec le compte `team-g-service` : chaque action est tracée sous le nom de l'équipe. Pour un conteneur : le sélectionner, puis la **petite flèche ▼** à côté de **Shutdown (Herunterfahren)**, puis **Stop (Stopp)**, puis confirmer (Ja). « Stop » coupe net, comme une vraie panne ; ne pas choisir **Reboot (Neustart)**, juste à côté, qui relance aussitôt le conteneur. Pour remettre en marche : **Start**.

**Ne jamais utiliser l'arrêt en masse** du serveur (Bulk Stop, Massen-Stopp, sur la ligne sc-pm-04 ou sc-pm-05) : il arrêterait aussi les machines des autres équipes.

**Toujours vérifier que la panne est réelle avant de conclure** : le conteneur arrêté doit répondre `UNREACHABLE`. Lors de notre premier essai, le conteneur était déjà reparti (redémarré trop tôt), et le test « réussissait » sans panne.

Pour tous les tests, **Où :** Gestion, dans `/root/task6-ansible` :

```bash
cd /root/task6-ansible
IP_LB=192.168.118.104
```

### 11.1 Panne d'un serveur web

1. Proxmox (`team-g-service`) : sc-pm-04, **2683 (team-g-lxc-83)**, Stop. Capture de la tâche « CT 2683 - Stop » en bas de l'écran (ou de l'historique des tâches du conteneur), avec l'utilisateur `team-g-service@pve`.
2. Attendre une dizaine de secondes (HAProxy retire un serveur après 3 contrôles ratés, un toutes les 2 secondes), puis :

```bash
ansible team-g-lxc-83 -a "uptime"
for i in 1 2 3 4; do curl -sk -o /dev/null -w '%{http_code}\n' https://$IP_LB/; done
curl -s "http://$IP_LB:8404/;csv" | cut -d, -f1,2,18 | grep team-g-lxc
```

**Attendu :** `team-g-lxc-83 | UNREACHABLE` (`No route to host`) ; quatre fois `200` ; `team-g-lxc-83` à `DOWN` dans `wp_all` et `wp_admin`, 82 et 84 à `UP`.

3. Proxmox : **Start** sur 2683, attendre 15 secondes, puis :

```bash
ansible team-g-lxc-83 -a "uptime"
curl -s "http://$IP_LB:8404/;csv" | cut -d, -f1,2,18 | grep team-g-lxc
```

**Attendu :** `up 0 min` ou `up 1 min`, et les 3 serveurs `UP` : HAProxy remet 83 dans la boucle tout seul.

### 11.2 Panne complète d'un serveur Proxmox (simulée)

On simule la perte de sc-pm-05 en arrêtant ses deux conteneurs : **2684** (WordPress 3) et **2687** (Galera 3). On perd un serveur web et un nœud de base en même temps.

1. Proxmox : sc-pm-05, **2684**, Stop ; puis **2687**, Stop. Les deux icônes deviennent grises.
2. Quinze secondes plus tard :

```bash
ansible team-g-lxc-84,team-g-lxc-87 -a "uptime"
for i in 1 2 3 4; do curl -sk -o /dev/null -w '%{http_code}\n' https://$IP_LB/; done
ansible team-g-lxc-85 -a "mysql -Nse \"SHOW STATUS LIKE 'wsrep_cluster_size'\""
curl -s "http://$IP_LB:8404/;csv" | cut -d, -f1,2,18 | grep team-g-lxc
```

**Attendu :** 84 et 87 `UNREACHABLE` ; quatre fois `200` ; `wsrep_cluster_size 2` (Galera garde la majorité, 2 sur 3, et accepte les écritures) ; `team-g-lxc-84` à `DOWN`, 82 et 83 à `UP`.

3. **Pendant la panne**, dans le navigateur : wp-admin, Posts, Add New Post, titre **Test panne sc-pm-05**, un mot de contenu, Publish (deux fois). Capture du message « Post published ».

**Ne pas redémarrer 84 et 87 avant d'avoir publié l'article.**

### 11.3 Retour du serveur et resynchronisation

1. Proxmox : **Start** sur **2687** d'abord (la base), puis sur **2684**.
2. Attendre une bonne minute (Galera 3 redémarre, retrouve les autres, rattrape son retard), puis :

```bash
ansible db -a "mysql -Nse \"SHOW STATUS WHERE Variable_name IN ('wsrep_cluster_size','wsrep_local_state_comment')\""
ansible db -a "mysql -Nse \"SELECT ID, post_date_gmt, post_title FROM wordpress.wp_posts WHERE post_type='post' AND post_status='publish' ORDER BY ID DESC LIMIT 1\""
ansible team-g-lxc-87 -a "uptime -s"
ansible team-g-lxc-84 -a "wp post list --path=/var/www/wordpress --allow-root --post_status=publish --fields=ID,post_title"
curl -s "http://$IP_LB:8404/;csv" | cut -d, -f1,2,18 | grep team-g-lxc
```

**Attendu :**
- `wsrep_cluster_size 3` et `Synced` sur les 3 nœuds ;
- l'article **Test panne sc-pm-05** sur les 3 nœuds, y compris 87, qui était éteint quand il a été écrit ;
- **la preuve par l'heure :** la date de l'article (`post_date_gmt`, en UTC) est **antérieure** à l'heure de démarrage de 87 (`uptime -s`, en UTC aussi). Chez nous : article à 00:44:17, retour de 87 à 00:45:10. 87 ne l'a pas reçu en direct, il l'a rattrapé ;
- sur 84, l'article apparaît dans la liste : WordPress 3 le lit dans sa propre base, 87 ;
- les 3 serveurs web `UP`.

Le filtre `post_type='post' AND post_status='publish'` est nécessaire : la table `wp_posts` contient aussi des révisions et des brouillons automatiques, qui peuvent tomber en dernière ligne.

### 11.4 Isolation réseau

Depuis la machine de gestion, qui est sur le réseau public comme un visiteur, on essaie de joindre directement une base et un serveur web.

```bash
timeout 3 bash -c '</dev/tcp/10.36.0.21/3306' && echo OUVERT || echo FERME
curl -s -m 3 http://10.35.0.11/ >/dev/null && echo OUVERT || echo FERME
```

**Attendu :** deux fois `FERME`.

Ce premier test montre seulement que le réseau public ne connaît pas de chemin vers les VLAN. Le test suivant est plus sévère : on envoie les paquets **directement au load balancer**, comme le ferait quelqu'un qui sait qu'il est la passerelle, puis on retire ces routes provisoires.

```bash
ip route add 10.35.0.0/24 via 192.168.118.104
ip route add 10.36.0.0/24 via 192.168.118.104
timeout 3 bash -c '</dev/tcp/10.36.0.21/3306' && echo OUVERT || echo FERME
curl -s -m 3 http://10.35.0.11/ >/dev/null && echo OUVERT || echo FERME
ip route del 10.35.0.0/24 via 192.168.118.104
ip route del 10.36.0.0/24 via 192.168.118.104
ip route | grep -E '10\.3[56]\.' || echo "routes provisoires retirees"
```

**Attendu :** encore deux fois `FERME`, puis `routes provisoires retirees`. Le pare-feu du load balancer (étape 7) ne laisse rien entrer du réseau public vers les VLAN. Deuxième barrière côté base : l'utilisateur `wordpress` n'est accepté que depuis `10.36.0.%`.

Dans le navigateur du PC : **http://192.168.118.104:8404** doit répondre **403 Forbidden** (statistiques réservées à la machine de gestion), et **http://10.35.0.11** ne doit pas se charger.

### 11.5 Idempotence et reproductibilité

Relancer le code quand tout est en place ne doit rien changer.

```bash
cd /root/task6-ansible && ansible-playbook 01-gateway.yml 02-galera.yml 03-db-users.yml 04-wordpress.yml 05-haproxy.yml
```

**Attendu :** `changed=0` sur les 7 conteneurs. (Ne pas ajouter `06-demo-lb.yml` à cette liste : il installe la démo de l'étape 12.)

Puis OpenTofu. La session SSH a souvent été rouverte depuis l'étape 5 : le jeton n'est plus en mémoire, on le recolle (ligne seule, puis le jeton à l'invite) :

```bash
cd /root/task6-tofu
unset PROXMOX_VE_API_TOKEN; until [ -n "$PROXMOX_VE_API_TOKEN" ]; do read -rsp "Jeton : " PROXMOX_VE_API_TOKEN; echo; done; export PROXMOX_VE_API_TOKEN
```

```bash
tofu plan
```

**Attendu :** `No changes. Your infrastructure matches the configuration.` Les arrêts et redémarrages faits dans l'interface n'ont laissé aucun écart avec le code. **Seulement `plan`, jamais `apply` ici.** Si le plan propose un changement, et surtout un `destroy` ou `must be replaced`, ne rien faire et chercher la cause.

### 11.6 Tests dans le navigateur

Les pages se ressemblent quel que soit le serveur qui répond : c'est voulu. On teste ici le comportement. Pour voir le site comme un visiteur non connecté, ouvrir une **fenêtre InPrivate** (Edge : `Ctrl+Maj+N`) ; garder la fenêtre normale pour wp-admin. Recharger toujours avec **Ctrl+F5** (un simple F5 peut réafficher la copie en mémoire du navigateur).

| Test | Faire | Voir | Ce que ça prouve |
|---|---|---|---|
| HTTPS obligatoire | ouvrir `http://192.168.118.104` | la barre d'adresse passe à `https://` | redirection par HAProxy |
| Connexion partagée | connecté en admin, page d'accueil, 6 fois Ctrl+F5 | la barre noire d'administration reste | les 3 serveurs ont les mêmes clés (`vault_wp_salts`) et acceptent la même connexion |
| Article | publier un article dans wp-admin | il apparaît dans la fenêtre InPrivate, à chaque Ctrl+F5 | écrit par 82 dans 85, lu par 83 et 84 dans 86 et 87 : Galera |
| Commentaire | InPrivate : commenter « Hello world! » ; wp-admin, Comments : approuver | le commentaire s'affiche sous l'article | écrit par n'importe quel serveur, lu par l'admin sur 82 |
| Image | wp-admin, Media : envoyer une **petite** image (moins de 2 Mo, limite PHP par défaut), l'insérer dans un article ; InPrivate : 10 fois Ctrl+F5 | l'image s'affiche à chaque fois | la règle `is_upload` envoie les images vers 82, le seul qui les a |
| Ce qui reste fermé | ouvrir `http://192.168.118.104:8404` et `http://10.35.0.11` | `403 Forbidden`, puis délai dépassé | statistiques réservées, serveurs internes injoignables |
| Panne de WordPress 1 | Proxmox : Stop sur 2682, 15 s, naviguer ; puis Start | le site et wp-admin marchent (bascule sur 83), mais l'image du test « Image » ne s'affiche plus ; elle revient après Start | secours de l'administration, et limite connue des images |

Contrôle complémentaire de la règle d'administration, après avoir utilisé wp-admin :

```bash
ansible wp -m ansible.builtin.shell -a "grep -c ' /wp-admin' /var/log/apache2/other_vhosts_access.log || true"
```

**Attendu :** un nombre élevé sur 82, `0` sur 83 et 84 (tant que 82 n'est jamais tombé pendant que vous administriez).

Pour voir la répartition elle-même, voir l'étape 12.

---

## Étape 12 : démonstration en couleurs (facultatif)

Pour une présentation, on peut rendre la répartition visible : chaque serveur web colore le fond des pages publiques avec sa propre couleur et affiche un bandeau « Servi par team-g-lxc-8x ». À chaque Ctrl+F5, la couleur change.

| Serveur | Fond | Bandeau |
|---|---|---|
| 82 | vert clair | Servi par team-g-lxc-82 |
| 83 | bleu clair | Servi par team-g-lxc-83 |
| 84 | rouge clair | Servi par team-g-lxc-84 |

On ne peut pas le régler dans WordPress : les couleurs et le thème sont dans la base, partagée par Galera, donc un réglage changerait partout. On passe par un petit plugin chargé automatiquement (un « mu-plugin »), posé par Ansible sur chaque serveur avec sa couleur. wp-admin n'est pas touché.

**Où :** Gestion, dans `/root/task6-ansible`.

```bash
cd /root/task6-ansible
cat > templates/lb-demo.php.j2 <<'EOF'
<?php
/*
 * Plugin Name: Demo load balancer (Task 6)
 * Description: Shows which web server answered. Installed and removed by 06-demo-lb.yml.
 */
add_action('wp_head', function () {
    echo '<style>body{background-color:{{ demo_colors[inventory_hostname] }} !important}</style>';
});
add_action('wp_footer', function () {
    echo '<div style="position:fixed;left:0;right:0;bottom:0;z-index:99999;padding:8px;'
       . 'text-align:center;font:bold 16px sans-serif;color:#fff;background:#000">'
       . 'Servi par {{ inventory_hostname }}</div>';
});
EOF
cat > 06-demo-lb.yml <<'EOF'
- name: Load balancer demo (background colour and server name)
  hosts: wp
  vars:
    demo_state: present
    demo_colors:
      team-g-lxc-82: "#d8f5d0"
      team-g-lxc-83: "#d0e4ff"
      team-g-lxc-84: "#ffd6d6"
  tasks:
    - name: mu-plugins folder
      ansible.builtin.file:
        path: /var/www/wordpress/wp-content/mu-plugins
        state: directory
        owner: www-data
        group: www-data
        mode: "0755"
    - name: Demo plugin installed
      ansible.builtin.template:
        src: templates/lb-demo.php.j2
        dest: /var/www/wordpress/wp-content/mu-plugins/lb-demo.php
        owner: www-data
        group: www-data
        mode: "0644"
        validate: php -l %s
      when: demo_state == "present"
    - name: Demo plugin removed
      ansible.builtin.file:
        path: /var/www/wordpress/wp-content/mu-plugins/lb-demo.php
        state: absent
      when: demo_state == "absent"
EOF
ansible-playbook 06-demo-lb.yml
for i in 1 2 3 4 5 6; do curl -sk https://192.168.118.104/ | grep -o 'Servi par team-g-lxc-8[2-4]'; done
```

`validate: php -l %s` fait vérifier la syntaxe PHP sur chaque serveur **avant** de poser le fichier : une erreur dans un mu-plugin casserait tout le site.

**Attendu :** `failed=0` pour 82, 83 et 84, puis les 3 noms qui tournent. Dans le navigateur, **https://192.168.118.104** et plusieurs Ctrl+F5 : vert, bleu, rouge. Combiné avec le test « Panne de WordPress 1 » de 11.6, le vert disparaît pendant la panne et revient après Start.

**Retirer la démo** (après la présentation : elle montre les noms internes des serveurs à n'importe quel visiteur) :

```bash
ansible-playbook 06-demo-lb.yml -e demo_state=absent
```

---

## Étape 13 : mettre le code dans le dépôt

La machine de gestion est la référence : c'est là que le code a tourné. À la fin, on le copie dans le dépôt Git, sur le PC.

**Où :** PC (PowerShell), dans le dossier du dépôt (invite `PS C:\...\CloudAutomation>`), **pas** dans la session SSH : sinon `scp` répond `Could not resolve hostname c`.

**OpenTofu** (à la racine du dépôt) :

```powershell
scp "root@192.168.118.103:/root/task6-tofu/*.tf" .
scp root@192.168.118.103:/root/task6-tofu/.terraform.lock.hcl .
scp root@192.168.118.103:/root/task6-tofu/terraform.tfvars .\terraform.tfvars.example
```

`terraform.tfvars` est copié sous le nom `terraform.tfvars.example` : il ne contient aucun secret, et le `.gitignore` du dépôt exclut les `*.tfvars`. `.terraform.lock.hcl` fixe la version du fournisseur et doit aller dans le dépôt.

**Ansible** (dossier `ansible/`). `scp -r` vers un dossier qui existe déjà créerait un sous-dossier : on renomme d'abord l'ancien.

```powershell
if (Test-Path .\ansible) { Rename-Item .\ansible ansible-ancien }
scp -r root@192.168.118.103:/root/task6-ansible .\ansible
```

Vérifier, puis supprimer `ansible-ancien`. Le mot de passe du coffre (`/root/.vault_pass`) est en dehors du dossier et n'est pas copié.

**Ne jamais mettre dans le dépôt :** `terraform.tfvars`, `*.tfstate`, `*.plan`, le dossier `.terraform/`, le jeton, un mot de passe. `group_vars/all/vault.yml` est chiffré, mais quiconque a le mot de passe du coffre peut le lire : le publier ou non est une décision d'équipe. Sans lui, un redéploiement refait l'étape 6.2.

Le commit et le push se font avec l'accord de l'équipe.

---

## Dépannage

| Ce qui s'affiche | Cause | Correction |
|---|---|---|
| Le Shell de Proxmox demande un login | connecté avec le compte d'équipe, pas en root | se déconnecter, se reconnecter en `root`, royaume Linux PAM (1.1) |
| Coller ne marche pas dans le Shell du navigateur | raccourci différent | `Ctrl+Maj+V`, ou clic droit puis Coller |
| L'affichage d'un collage est illisible dans VS Code | le terminal Windows réécrit les lignes | affichage seulement ; vérifier avec `ls`, `cat`, ne pas recoller en boucle |
| `Das Token "&&" ist ... kein gültiges`, `chmod ... nicht erkannt` | un bloc Linux collé dans PowerShell | regarder l'invite ; ces blocs vont dans Gestion |
| `Could not resolve hostname c` avec `scp` | `scp` lancé dans la session SSH | taper `exit`, puis relancer dans PowerShell (`PS C:\...>`) |
| `-bash: !tofu=...: event not found` | le jeton a été tapé dans la commande au lieu de l'invite | utiliser la ligne `until ... read -rsp "Jeton : "` telle quelle, coller le jeton à l'invite ; si le jeton s'est affiché, le changer |
| `HTTP 401`, réponses vides, `JSONDecodeError`, faux « PRIS » en 5.2 | jeton absent (nouvelle session) ou faux | `echo ${#PROXMOX_VE_API_TOKEN}` doit donner 60 ; sinon refaire 5.2, point A |
| `HTTP 000` en 5.2 | réseau ou certificat | vérifier le VPN et l'adresse dans `terraform.tfvars` |
| `droits: command not found` | vérification lancée hors de Gestion, ou terminal rouvert | relancer 5.2 (points A et B) dans Gestion |
| `ERROR: Ansible could not initialize the preferred locale` | langue absente du conteneur | étape 4.3, point B |
| `pct create` : `storage ... does not exist` ou `no such template` | mauvais stockage, ou template absent | refaire 1.3 et 3.1 |
| `tofu apply` : `403 Permission check failed` | un droit du jeton manque (souvent `/vms/<id>` après une suppression) | refaire le bloc de droits de 3.3 en root ; le chemin cité dans le message dit lequel |
| `tofu apply` : `vmid 268x already exists` | un conteneur reste d'un essai précédent | inventaire 1.4, puis étape 2 si c'est bien un ancien essai |
| `tofu plan` annonce un `destroy` | le code ou l'état a changé | ne pas appliquer ; comprendre d'abord |
| `UNREACHABLE` pour les conteneurs internes | load balancer arrêté, ou clé absente | `ssh root@192.168.118.104`, puis `ssh -J root@192.168.118.104 root@10.35.0.11` (5.4) |
| `apt update` échoue dans un conteneur des VLAN | pas encore de passerelle | normal avant l'étape 7 ; après, relancer `ansible-playbook 01-gateway.yml` |
| `No such file or directory: b'curl'` | `curl` absent du load balancer | `01-gateway.yml` l'installe : le relancer |
| `wsrep_cluster_size` vaut 1 | les nœuds 2 et 3 n'ont pas rejoint | vérifier `ping 10.36.0.21` depuis un autre nœud ; refaire 8.2 dans l'ordre, sans relancer `galera_new_cluster` si le cluster tourne déjà |
| `wsrep_incoming_addresses` avec `:0` | affichage automatique de MariaDB | sans effet ; vérifier le port avec `ss` (8.2) |
| `DEPRECATION WARNING` sur `community.mysql` | modules annoncés comme remplacés | sans effet avec les versions actuelles |
| « Error establishing a database connection » | WordPress ne joint pas sa base | `ansible db -a "systemctl status mariadb"` ; vérifier `DB_HOST` (étape 9) ; refaire 8.3 |
| Une tâche WordPress échoue avec « output has been hidden » | `no_log` masque l'erreur | relancer à la main `wp core install ...` sur 82 pour voir le message |
| `error.log` d'Apache grossit vite | contrôles de santé HTTP/1.0 sans nom de site | vérifier le modèle HAProxy de l'étape 10.1, relancer `05-haproxy.yml` |
| Un test de panne « réussit » mais HAProxy voit le serveur `UP` | la panne n'a pas eu lieu (Reboot au lieu de Stop, ou Start trop tôt) | `ansible <nom> -a uptime` doit répondre `UNREACHABLE` ; refaire le Stop |
| Le comptage `/wp-admin` donne 0 partout | mauvais journal | `other_vhosts_access.log`, pas `access.log` |
| Envoi d'image refusé | fichier de plus de 2 Mo | prendre une image plus petite |
| Le navigateur n'ouvre pas `https://192.168.118.104` | hors du réseau de l'université | activer le VPN ; accepter l'alerte de certificat |
| Toujours le même serveur au rechargement | copie du navigateur | `Ctrl+F5` |

---

## Démonter ou recommencer

**Recréer les 7 conteneurs sans toucher à la machine de gestion :**

```bash
cd /root/task6-tofu && tofu destroy
```

`tofu destroy` affiche ce qu'il va supprimer et demande `yes` : vérifier qu'il ne s'agit que de 2681 à 2687. Il supprime les 7 conteneurs et leurs disques, et seulement eux.

**Attention, avant de relancer `tofu apply` :** quand un conteneur est supprimé, Proxmox supprime toujours les droits posés sur `/vms/<id>`. Les 7 droits PVEVMAdmin du jeton disparaissent donc avec les conteneurs. Il faut les reposer en root (Shell root, la boucle `for id in 2681 ... 2687` de l'étape 3.3) avant de refaire 5.3. Ensuite, refaire les étapes 6.3 à 11 (le coffre et le dossier Ansible restent sur Gestion ; les clés SSH des anciens conteneurs sont à retirer de `~/.ssh/known_hosts` avec `ssh-keygen -R <ip>` si SSH proteste).

**Tout supprimer, machine de gestion comprise :** `tofu destroy` d'abord, puis, en root, supprimer 2680 (interface Proxmox : Stop, puis More, Remove, cocher Purge). Le jeton `tofu` peut rester ou être retiré (`pveum user token remove team-g-service@pve tofu`).

**Ne jamais lancer `tofu` depuis un autre dossier** que `/root/task6-tofu` sur Gestion : un autre fichier d'état décrirait d'autres conteneurs.

---

## Limites connues

- **Point unique de défaillance :** le load balancer. S'il tombe, tout le site tombe. Le prof a confirmé qu'une IP partagée entre deux load balancers n'est pas possible sur StudiCloud. La machine de gestion est aussi unique, mais le site tourne sans elle.
- **Galera :** si deux nœuds sur trois tombent en même temps, le dernier perd la majorité et refuse les écritures. C'est voulu : Galera évite ainsi deux bases divergentes. Si les trois s'arrêtent, il faut redémarrer le cluster en fondateur depuis le nœud le plus à jour (celui qui a `safe_to_bootstrap: 1` dans `/var/lib/mysql/grastate.dat`) ; ce cas n'a pas été testé ici.
- **Images envoyées :** elles ne sont enregistrées que sur WordPress 1. Si 82 tombe, le site reste en ligne mais ces images ne s'affichent plus, et les nouveaux envois partent sur 83 sans être recopiés. Les articles, eux, sont en base et partagés.
- **Chaque WordPress dépend de la base de son serveur** (`DB_HOST`). Si une base tombe seule, le WordPress du même serveur échoue à ses contrôles de santé et HAProxy le retire.
- **Certificat auto-signé :** le navigateur affiche une alerte. Un certificat reconnu demanderait un nom de domaine public.
- **Journaux d'Apache :** ils montrent l'adresse du load balancer (10.35.0.1), pas celle du visiteur. HAProxy envoie bien `X-Forwarded-For`, mais Apache ne l'utilise pas sans `mod_remoteip`.
- **Droits par numéro (jeton) :** ils disparaissent avec les conteneurs (voir [Démonter ou recommencer](#démonter-ou-recommencer)).
- **Configuration du cours :** les comptes de service de toutes les équipes ont PVEAdmin sur tout le cluster. Le jeton à droits séparés limite OpenTofu, pas le compte.
- **Isolation :** le load balancer a l'adresse 10.36.0.1 dans le VLAN36, donc la règle MariaDB `'wordpress'@'10.36.0.%'` le couvre aussi. L'isolation tient depuis le réseau public, pas depuis le load balancer lui-même.
- **Modules MySQL d'Ansible :** `community.mysql` annonce la fin de la prise en charge de MariaDB dans sa version 6.0.0, au profit de `ansible.mariadb`. À reprendre si la machine de gestion passe à une version d'Ansible qui l'embarque.
