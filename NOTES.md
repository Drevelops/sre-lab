#Identity & time

sudo hostnamectl set-hostname prod-01
sudo timedatectl set-timezone America/Phoenix
timedatectl status

#Verify SSH Hardening

sudo sshd -T | grep -Ei 'passwordauthentication|permitrootlogin'

#patch & auto-update

sudo apt update && sudo apt upgrade -y
sudo apt install -y unattended-upgrades
sudo dpkg-reconfigure --priority=low unattended-upgrades

#Tools & baseline
sudo apt install -y tmux htop curl git vim

free -h
df -h
lsblk
systemctl list-units --failed
uptime

###Baselines

free -h
               total        used        free      shared  buff/cache   available
Mem:           1.8Gi       408Mi       466Mi       940Ki       1.1Gi       1.4Gi
Swap:             0B          0B          0B

 df -h
Filesystem       Size  Used Avail Use% Mounted on
/dev/root         19G  2.5G   16G  14% /
tmpfs            919M     0  919M   0% /dev/shm
tmpfs            368M  920K  367M   1% /run
tmpfs            5.0M     0  5.0M   0% /run/lock
efivarfs         128K  3.1K  125K   3% /sys/firmware/efi/efivars
/dev/nvme0n1p16  891M  149M  680M  18% /boot
/dev/nvme0n1p15   98M  6.4M   92M   7% /boot/efi
tmpfs            184M   12K  184M   1% /run/user/1000

lsblk
NAME         MAJ:MIN RM  SIZE RO TYPE MOUNTPOINTS
loop0          7:0    0 24.3M  1 loop /snap/amazon-ssm-agent/13348
loop1          7:1    0 43.4M  1 loop /snap/snapd/27407
loop2          7:2    0   69M  1 loop /snap/core22/2412
nvme0n1      259:0    0   20G  0 disk
├─nvme0n1p1  259:1    0   19G  0 part /
├─nvme0n1p15 259:2    0   99M  0 part /boot/efi
└─nvme0n1p16 259:3    0  923M  0 part /boot

systemctl list-units --failed
  UNIT LOAD ACTIVE SUB DESCRIPTION

0 loaded units listed.

uptime
 17:15:39 up 28 min,  1 user,  load average: 0.00, 0.03, 0.06

