# Shared settings for the dev loop. Override any of these in the environment
# or in tools/dev/env.local.sh (git-ignored).
here_dev=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$here_dev/../.." && pwd)}
[ -f "$here_dev/env.local.sh" ] && . "$here_dev/env.local.sh"

KDIR=${KDIR:-$REPO/../linux}                 # kernel tree with kernel/patches applied
PHONE=${PHONE:-$(pmbootstrap config user 2>/dev/null || echo user)@172.16.42.1}
LOGDIR=${LOGDIR:-$REPO/logs}
CACHE=${CACHE:-$REPO/.cache}
REF_DTS=${REF_DTS:-$REPO/../backup/live.dts}  # downstream DT dumped from Android
REF_KERNEL=${REF_KERNEL:-$REPO/../los-kernel} # LineageOS kernel source
DTB=qcom/sm6225-motorola-hawao.dtb

SSH="ssh -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$CACHE/known_hosts"
mkdir -p "$LOGDIR" "$CACHE"

kmake() {
	# LOCALVERSION= keeps the release string identical to the package build
	# (no "+"), so modules match the installed initramfs and /lib/modules.
	make -C "$KDIR" ARCH=arm64 LLVM=1 DTC_FLAGS=-@ LOCALVERSION= -j"$(nproc)" "$@"
}

phone() { $SSH "$PHONE" "$@"; }

wait_phone() {
	t=${1:-180}
	while [ "$t" -gt 0 ]; do
		phone true 2>/dev/null && return 0
		sleep 2; t=$((t - 2))
	done
	return 1
}
