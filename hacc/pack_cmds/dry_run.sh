# dry run of a .cmds file with stand-ins for the session (ssh, scp, on, st, loom_rccl): finds unset variables and silent steps before a booking: bash dry_run.sh <file.cmds> [file sourced before it]
set -u; D=$(mktemp -d); mkdir $D/bin; printf '#!/bin/sh\nexit 0\n' > $D/bin/scp; printf "#!/bin/sh\nexit 0\n" > $D/bin/sleep; printf "#!/bin/sh\ncat > /dev/null\n" > $D/bin/ssh; chmod +x $D/bin/*; PATH=$D/bin:$PATH
OUT=$D/out; mkdir $OUT; G=srv; W=/w; GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage-split; PORT=1000; LAND=12
clean() { grep -v '^$'; }; say() { echo "== $*"; }; st() { echo "STRM down: 0"; }
on() { local r; case "$1" in *csrs\ 256=*) echo "${1##*256=}" > $D/land; echo set;; *csrs\ 256*) echo "256 0 $(cat $D/land 2>/dev/null || echo 0)";; *gpu_rdma\ *) m=${1#*./gpu_rdma }; echo "GPU RDMA ${m%% *} PASS";; *make*lean*) echo "lean 1 rc 0"; echo "lean 2 rc 0";; *gpu_moe_*\ server*|*gpu_moe\ server*|*gpu_moe\ 127*|*gpu_moe_*\ 127*) echo "GPU MOE PASS";; *md5sum*) echo md5;; *echo*) echo x;; *) :;; esac | clean; }
loom_rccl() { for r in 0 1; do echo "ok   x 67108864 B: wrong values 0; p50 5800.0 us (under a large entry)" > "$OUT/rccl_$1.rank$r.log"; done; /run/current-system/sw/bin/sleep 0.05; }
set -o pipefail; [ -n "${2:-}" ] && source <(sed -n '/^link()/p;/^rm -f/p' "$2"); source "$1"; echo "files: $(ls $OUT | wc -l)"; ls $OUT | head -60 | tr '\n' ' '
