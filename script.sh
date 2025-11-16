#!/bin/bash
set -euo pipefail

#vars
CGROUP_BASE="/sys/fs/cgroup"
CONTAINER_NAME="web-container"
CURR_DIR="/home/ines/Bureau/devops2"
VOLUME_CONT="/shared"
VOLUME_HOST="/tmp/container_host_share"

#config réseau
NETWORK="10.0.0.0/24"
VETH_CONT="veth1"
VETH_HOST="veth0"
CONTAINER_IP="10.0.0.2"
HOST_IP="10.0.0.3"


sudo rm -rf /tmp/chrootfs
mkdir /tmp/chrootfs
cd /tmp/chrootfs

echo "utilisation busybox pour le systeme de fichier "
sudo docker rm -f busybox > /dev/null 2>&1 || true
docker run --name busybox busybox 
#export de system de fichier sous forme de flux .tar puis decompress dans chrootfs
docker export busybox | tar -xC /tmp/chrootfs 
docker rm busybox > /dev/null

echo "compilation code"
cd $CURR_DIR
gcc -static -o web_generator_static web_generator.c
cp web_generator_static /tmp/chrootfs/web_generator 
chmod +x /tmp/chrootfs/web_generator

echo "creation de point de montage dans le conteneur"
sudo mkdir -p "$VOLUME_HOST"
sudo mkdir -p /tmp/chrootfs$VOLUME_CONT

echo "creation cgroup pour limiter les ressource cpu "
sudo mkdir -p "$CGROUP_BASE/$CONTAINER_NAME"
echo "+memory +cpu" | sudo tee "$CGROUP_BASE/cgroup.subtree_control"
echo "100000000" | sudo tee "$CGROUP_BASE/$CONTAINER_NAME/memory.max"
echo "50000 100000" | sudo tee "$CGROUP_BASE/$CONTAINER_NAME/cpu.max"

# creation d'une paire d'interfaces virtuelles
sudo ip link add $VETH_HOST type veth peer name $VETH_CONTAINER

# Configuration de l'interface hôte
sudo ip link set $VETH_HOST up
sudo ip addr add $HOST_IP/24 dev $VETH_HOST

echo " creation de namespace pour le conteneur +montage de systeme de fichier "

sudo unshare --mount --uts --ipc --net --pid --fork --user --map-root-user \
    bash -c "
        hostname $CONTAINER_NAME
        echo 'Hostname:' \$(hostname)
        
        echo 'Montage des systèmes de fichiers'
        mount -t proc proc /tmp/chrootfs/proc
        mount -t sysfs sysfs /tmp/chrootfs/sys
        mount -t tmpfs tmpfs /tmp/chrootfs/tmp
        
        echo 'Montage de volume partagé'
        mount --bind $VOLUME_HOST /tmp/chrootfs$VOLUME_CONT

        # l'interface loopback
        ip link set dev lo up
        
        # Déplacer l'interface veth dans le namespace actuel
        ip link set dev $VETH_CONTAINER up
        ip addr add $CONTAINER_IP/24 dev $VETH_CONTAINER
        
        # Configurer la route par défaut
        ip route add default via $HOST_IP
        
        echo ' Interface réseau:' 
        ip addr show $VETH_CONTAINER

        echo 'PID dans le namespace actuelle evaluer par le shell interieur du namespace:' \$\$
        echo 'PPID dans le namespace:' \$PPID
        echo 'verification du volume partage'
        ls -la /tmp/chrootfs$VOLUME_CONT/
        
        exec chroot /tmp/chrootfs /web_generator
    " &


#var $! contien le pid du dernier processus lancer en arriére plan 
CONTAINER_PID=$!
echo '$CONTAINER_PID' 

#Déplacement de l'interface veth dans le namespace du conteneur
sudo ip link set $VETH_CONTAINER netns $CONTAINER_PID

echo " Application des limites "
echo "$CONTAINER_PID" | sudo tee "$CGROUP_BASE/$CONTAINER_NAME/cgroup.procs" > /dev/null

echo ""
echo " CONTENEUR OPÉRATIONNEL!"
echo " PID: $CONTAINER_PID"

# Vérification que le processus tourne
#ps aux | grep web_generator
#ines       48183  0.0  0.0   9240  2248 pts/0    S+   19:06   0:00 grep --color=auto web_generator
#cat /sys/fs/cgroup/web_container/memory.current
#cat /sys/fs/cgroup/web_container/memory.max
#cat /sys/fs/cgroup/web_container/cpu.max

# Vérifier que le processus est bien dans le cgroup
#cat /sys/fs/cgroup/web_container/cgroup.procs