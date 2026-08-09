
# NOTES.md — prod-01

Manual configuration log for the SRE lab host. Every command run by hand lands
here, with the reasoning behind it. This file is the source material for the
Ansible playbook in week 4.

**Host:** `prod-01` · AWS EC2 `t4g.small` (2 vCPU ARM64, 2 GB) · Ubuntu 24.04 LTS
**Region:** us-west-2 · **Provisioned by:** `terraform/main.tf`

---

## 2026-08-08 — Week 1: base configuration

### Identity & time

```bash
sudo hostnamectl set-hostname prod-01
sudo timedatectl set-timezone America/Phoenix
timedatectl status
```

Set to `America/Phoenix` rather than UTC so log timestamps line up with when I
was actually at the keyboard — easier while I'm the only operator.

**Revisit this.** Production systems normally run UTC. Arizona doesn't observe
DST so there's no clock-jump hazard, but the moment a second host exists in
another region, correlating logs across timezones becomes a problem. Switch to
UTC before adding host #2.

Verified NTP sync is active. Every log correlation in weeks 9–11 depends on
clocks being right, so this is checked, not assumed.

### SSH hardening (verify, don't assume)

```bash
sudo sshd -T | grep -Ei 'passwordauthentication|permitrootlogin'
```

Canonical's AMI already ships with password auth disabled. Confirmed rather
than trusted. Nothing to change — but Ansible should *assert* this stays true
rather than skipping it, since a future AMI could change the default.

### Patching & unattended upgrades

```bash
sudo apt update && sudo apt upgrade -y
sudo apt install -y unattended-upgrades
sudo dpkg-reconfigure --priority=low unattended-upgrades
```

Security patches apply automatically. Trade-off accepted: an unattended upgrade
could in principle restart a service unexpectedly. For a lab that's the right
call — an unpatched internet-facing host is the bigger risk. Worth revisiting
once there's an SLO to protect.

### Tooling

```bash
sudo apt install -y tmux htop curl git vim
```

`tmux` matters most — it keeps long-running work alive across a dropped SSH
session.

---

## Baseline — 2026-08-08, prod-01, idle

**Conditions:** no services installed, no traffic, 28 min uptime.
This is the "healthy and empty" reference point.

### Memory

```
               total   used   free   shared  buff/cache   available
Mem:           1.8Gi  408Mi  466Mi    940Ki       1.1Gi       1.4Gi
Swap:             0B     0B     0B
```

**Key number: 1.4Gi available.** Read `available`, not `free` — Linux uses spare
RAM for page cache by design, so low `free` is normal and healthy.

No swap configured. On a 2 GB box the OOM killer is the realistic failure mode,
and it kills by heuristic — usually the largest process, which will be
Prometheus or Grafana, not whatever actually caused the pressure. Check
`dmesg -T | grep -i oom` when a service dies with nothing in its own logs.

### Disk

```
Filesystem       Size  Used Avail Use% Mounted on
/dev/root         19G  2.5G   16G  14% /
/dev/nvme0n1p16  891M  149M  680M  18% /boot
/dev/nvme0n1p15   98M  6.4M   92M   7% /boot/efi
```

**Key number: 14% on `/`.** 16G free is plenty of headroom for Prometheus TSDB.

Note `/boot` is a separate 891M partition already at 18% — kernel upgrades
accumulate there and it can fill independently of `/`. Worth watching; a full
`/boot` breaks kernel updates while `df -h /` still looks fine.

### Block devices

```
nvme0n1      20G  disk
├─nvme0n1p1  19G  part  /
├─nvme0n1p15 99M  part  /boot/efi
└─nvme0n1p16 923M part  /boot
```

20G EBS volume, ~19G usable after the boot partitions. No unmounted devices,
no gap between device size and partition size — so the filesystem is fully
grown into the volume.

Three snap loop devices present (`amazon-ssm-agent`, `snapd`, `core22`). They're
harmless but they clutter `lsblk` and `df` output — worth knowing they're
expected so they don't read as anomalies later.

### Services

```
0 loaded units listed.
```

No failed units. This should always be empty.

**Caveat:** a crash-looping service with `Restart=on-failure` shows as *active*,
not failed, because it just restarted. Catch those by checking whether a unit's
start time is suspiciously recent relative to host uptime.

### Load

```
17:15:39 up 28 min, 1 user, load average: 0.00, 0.03, 0.06
```

Idle. 2 vCPUs, so load 2.0 = fully committed, 4.0 = work queuing. Linux load
counts disk I/O wait as well as CPU, so high load with low CPU means I/O.

---

## Dead ends & gotchas

Things that cost real time. These are the entries worth rereading.

### `credential_process` infinite loop

Bridging `aws login` credentials into Terraform via `credential_process` in the
`[default]` profile creates a self-reference: `default -> default`. The CLI
detects it and errors rather than hanging.

**Workaround in use:** export credentials to environment variables instead.

```bash
alias awsenv='unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN; eval "$(aws configure export-credentials --format env)"'
```

The proper fix is a named profile (`[profile sre]` holding the login session,
`[default]` pointing at it via `credential_process --profile sre`). Didn't get
it working; env vars are fine and cost one command per session.

### Session expiry mid-work

`aws login` sessions last ~12 hours. Expiry surfaces as `ExpiredToken` / HTTP 403
from STS, and Terraform fails at provider init.

**The trap:** stale env vars sit at the top of the credential chain and shadow a
freshly-refreshed session. `aws login` appears to succeed while
`get-caller-identity` still fails. Always `unset` before re-exporting — hence
the `unset` inside the alias above.

**Recovery:** `unset` → `aws login` → `eval` → retry.

### Terraform "No valid credential sources found"

The AWS provider walks a credential chain: env vars → `~/.aws/credentials` →
`credential_process` → SSO cache → EC2 IMDS. The error means *every* link came
up empty; the trailing IMDS timeout is just the last one failing on a machine
that isn't an EC2 instance. It doesn't indicate one specific broken thing.

### git push: "src refspec main does not match any"

Purely local — no branch named `main` exists. Either no commit has been made
yet, or the branch is still called `master` (`git branch -M main`). A *missing
remote repo* produces a different error, so this one is never about GitHub.

### WSL specifics

- Install AWS CLI from the official installer. `apt install awscli` gives v2's
  predecessor with no `aws login` at all.
- Keep the repo in `~/`, never `/mnt/c/`. `chmod 600` doesn't stick on the
  Windows filesystem and SSH refuses keys with loose permissions.
- Terraform must be installed inside WSL. A Windows-side binary reads
  `C:\Users\...\.aws\` and can't see the credentials `aws login` wrote to
  `/home/...`.
- `t4g.small` is **ARM64**. Download `arm64` binaries, not `amd64`.

---

## Ansible TODO

Candidate tasks extracted from the above, for the week 4 playbook.

- [ ] `hostname: prod-01`
- [ ] `timezone: America/Phoenix` (decide UTC before adding a second host)
- [ ] Assert `PasswordAuthentication no` and `PermitRootLogin no`
- [ ] Install and enable `unattended-upgrades`
- [ ] Install base packages: `tmux htop curl git vim`
- [ ] Consider a swapfile — 2 GB box, no swap, OOM risk once Prometheus is on
- [ ] Add a `/boot` disk-usage check (separate partition, fills independently)

---

## Next

**Week 2 — Apache.** Virtual hosts, TLS via Let's Encrypt, and a custom
`LogFormat` including `%D` (request duration in microseconds).

**Do not skip `%D`.** Every latency SLI from week 7 onward is computed from that
field. Adding it later means re-baselining with no historical data.
