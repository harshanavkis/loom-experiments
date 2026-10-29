#!/usr/bin/env bash
# 2026-10-15 copy of run_e1_rdma.sh: V80 sources with --read-ahead 2 (uwin_ra, in the standard V80 image), Loom = the QDMA U280 image.
# E1 baseline: plain Coyote RDMA (perf_rdma image on both U280s, CPU-posted
# writes; the sender does not wait for completions: this image reports none) from rose to amy, source in rose's host
# memory or V80 HBM (landing_client --src-v80: the U280 reads the V80 peer-to-
# peer), destination amy's host memory or V80 HBM (land_server --land-v80
# --stamp: amy's V80 engine times the landing, as for Loom). 64 MiB per run,
# write sizes 4 KiB .. 64 MiB, 3 runs. Then the Loom image back and Loom's
# program puts (regress step 7) for the same-day comparison. Run in tmux.
# Env: RDMA_IMG=<bit> replaces images.sh's U280_RDMA; TAG names the output dir (default rdma_vs_qdma);
# PRE_SETUP=1 first sets up the standard images (U280_LOOM + V80_LOOM) on both hosts, e.g. after another
# user reprogrammed the V80s (then V80_SETUP=- keeps the V80s as programmed for the RDMA image).
# V80_CLOCK: how a V80 landing is timed: trace (default since 2026-10-15: the V80 window's W-beat counter, first
# to last beat) or stamp (the V80 engine polls HBM: it slows the landing it times, measured 2026-10-15).
# CONTIGS: landing_client source layouts to run per point (default 1 since 2026-10-15): 0 = one message re-sent, 1 = a contiguous
# size-B source, every write its own bytes (one read stream); "0 1" = both. SKIP_STEP7=1: no Loom step 7 at the end.
# DSTS / SRCS: destinations / sources to run (default "host v80" each). RAS: landing_client --read-ahead modes per V80-source
# point (default 2): 1 = uwin_hbm, 2 = uwin_ra (axi_main), 3 = both; with RAS set the logs get a _ra<mode> suffix.
# PACES (or PACES_<msg> for one size): landing_client --pace-ns values per V80-source point (default 0 = back to back);
# with either set the logs get a _pace<ns> suffix. RUN_CTR=1: the source V80's read counters per run (--run-counters 1).
# MRRSS: max read request sizes (B: 128..4096) to set on rose's U280 (the reader) per point (default: setup's 512); logs get
# an _mrrs<B> suffix; 512 is set back at the end (the final setup also checks it).
# MAXMSGS: at most this many writes per run (default: 64 MiB / size), as Loom's program puts (regress step 7: <= 1024
# copies a run); with CONTIGS=0 every write re-sends the same msg-byte source buffer, as Loom's copies do.
# ACK=1 (2026-10-19): the sender waits for every completion (--wait 1) and the receiver's write-back ack (land_server --ack,
# landing_client --ack 1); the client's run rate is then the sender-seen ack's. SKIP_SETUP=1: the hosts are on U280_RDMA
# already; SKIP_BACK=1: stay on the RDMA image at the end (no Loom setup).
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
U280_RDMA=${RDMA_IMG:-$U280_RDMA}
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
T_HP=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_${TAG:-rdma_vs_qdma}; mkdir -p $OUT
echo "U280_RDMA $U280_RDMA md5 $(md5sum < $U280_RDMA | cut -c1-8); U280_LOOM $U280_LOOM; V80 ${V80_SETUP:-$V80_LOOM}" | tee $OUT/images.txt
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim ${HOG_MIN:-60} amy rose || exit 1   # 2026-10-15: exclusive hosts (hosthog)
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }

if [ -n "${PRE_SETUP:-}" ]; then
    $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM $V80_LOOM amy rose > $OUT/pre_setup.log 2>&1
    grep -E '^SETUP|FAILED' $OUT/pre_setup.log; [ "$(grep -c '^SETUP OK' $OUT/pre_setup.log)" = 2 ] || { echo "E1: standard pre-setup failed, stopping"; exit 1; }
fi
if [ -z "${SKIP_SETUP:-}" ]; then
for try in 1 2; do   # rose's V80 JTAG programming sometimes hangs once (documented); a second try
    $C/scripts/fpga/setup_loom_hosts.sh $U280_RDMA ${V80_SETUP:-$V80_LOOM} amy rose > $OUT/setup.log 2>&1
    [ "$(grep -c '^SETUP OK' $OUT/setup.log)" = 2 ] && break
done
grep -E '^SETUP|FAILED' $OUT/setup.log; [ "$(grep -c '^SETUP OK' $OUT/setup.log)" = 2 ] || { echo "E1: setup failed, stopping"; exit 1; }
fi
SIZE=67108864; PORT=20100
mrrs_set() { local v; case $1 in 128) v=0;; 256) v=1;; 512) v=2;; 1024) v=3;; 2048) v=4;; 4096) v=5;; *) echo "bad MRRS $1"; exit 1;; esac
    on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=${v}000:7000; sudo lspci -s e1:00.0 -vv | grep -oE 'MaxReadReq [0-9]+' | head -1"; }
for dst in ${DSTS:-host v80}; do for src in ${SRCS:-host v80}; do [ "$src$dst" = hosthost ] && [ -n "${SKIP_HOSTHOST:-}" ] && continue; for msg in ${MSGS:-4096 16384 65536 262144 1048576 4194304 16777216 67108864}; do
for cg in ${CONTIGS:-1}; do ras=2; [ $src = v80 ] && ras=${RAS:-2}; for ra in $ras; do
eval "pl=\${PACES_$msg:-\${PACES:-0}}"; [ $src = v80 ] || pl=0; for pace in $pl; do
for mrrs in ${MRRSS:-512}; do [ -n "${MRRSS:-}" ] && echo "rose U280 $(mrrs_set $mrrs)"
    l=$msg; while (( l % 4096 )); do l=$((l + msg)); done; sz=$((SIZE / l * l)); [ -n "${MAXMSGS:-}" ] && (( sz > MAXMSGS * l )) && sz=$((MAXMSGS * l))   # MSGS (env) may hold sizes that do not divide 64 MiB (7168): the largest multiple of msg and 4 KiB (V80 dma-buf export needs pages)
    PORT=$((PORT + 2)); L=$OUT/${src}_to_${dst}_$msg; [ $cg = 1 ] && L=${L}_contig; [ -n "${RAS:-}" ] && [ $src = v80 ] && L=${L}_ra$ra
    [ "$pl" != 0 ] && L=${L}_pace$pace; [ -n "${MRRSS:-}" ] && L=${L}_mrrs$mrrs
    sflags=""; [ $dst = v80 ] && sflags="--land-v80 --${V80_CLOCK:-trace}"; [ -n "${ACK:-}" ] && sflags="$sflags --ack"
    cflags="--contig $cg"; [ -n "${ACK:-}" ] && cflags="$cflags --wait 1 --ack 1"; [ $src = v80 ] && cflags="$cflags --src-v80 1 --read-ahead $ra --pace-ns $pace"; [ -n "${RUN_CTR:-}" ] && cflags="$cflags --run-counters 1"
    on amy "cd $T && sudo timeout 120 $N ./land_server --size $sz --msg $msg --reps ${REPS:-3} --port $PORT $sflags" > $L.server.log 2>&1 & sp=$!
    sleep 3
    TC=$T; [ $src = v80 ] && TC=$T_HP   # --read-ahead: the build_hp client (the build/ one predates it)
    on rose "cd $TC && sudo timeout 100 $N ./landing_client 131.159.102.20 --size $sz --msg $msg --reps ${REPS:-3} --gap-ms 50 --port $PORT --plain 1 $cflags" > $L.client.log 2>&1
    wait $sp
    echo "$src -> $dst $msg$([ $cg = 1 ] && echo ' contig')$([ $src = v80 ] && echo " ra$ra")$([ "$pl" != 0 ] && echo " pace $pace ns")$([ -n "${MRRSS:-}" ] && echo " MRRS $mrrs"): landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| $([ -n "${ACK:-}" ] && echo acked || echo posted) $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.client.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)|[0-9]+ of [0-9]+ words wrong' $L.server.log | tr '\n' ' ')"
done; done; done; done; done; done; done
[ -n "${MRRSS:-}" ] && echo "rose U280 back: $(mrrs_set 512)"
[ -z "${SKIP_BACK:-}" ] && { echo "=== Loom image back"
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM ${V80_SETUP:-$V80_LOOM} amy rose 2>&1 | grep -E '^SETUP|FAILED'; }
[ -n "${SKIP_STEP7:-}" ] || STEPS=7 $C/examples/loom_switch/regress.sh $OUT/loom_step7 | grep -E '^-- '
echo "E1: done $(date -Is), $OUT"
