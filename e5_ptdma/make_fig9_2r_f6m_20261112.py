"""2026-11-12 (owner: "the trends are as in the paper right? then just update the paper"): the two-rank Fig 9 input on the
f6m images as ONE symlink directory (plot_coll_absbars SESS[2], model E5PRE), MEASURED:
  Loom ag / a2a / bc (stepfid_2, stepfidst_2)          20261111_2010_lstep      (the rerun chain, complete)
  Loom rs / ar_ring 1 KiB .. 256 KiB (stepfid_2)       20261111_2019_redloom
  RDMA ag / a2a / bc, rs / ar_ring <= 256 KiB          20261111_2023_coll2f     (hoststepf)
  rs / ar_ring 1, 4, 16 MiB, both systems              the MEDIAN program start of 5 (20261112_0603..0709_redloom,
                                                       20261112_0607..0713_coll2f; 16 MiB reductions run 1.3x slow in about
                                                       40% of starts) -> an actual run, its reductions from the same run
run in ~/loom-experiments/e5_ptdma inside e8-astrasim's nix-shell:  python3 -I make_fig9_2r_f6m_20261112.py"""
import os, sys, glob, statistics
sys.path.insert(0, os.getcwd())
import plot_coll_stage as P

OUT = '20261112_fig9_2r_f6m'
LOOM_MULTI = ['20261112_0603_redloom', '20261112_0619_redloom', '20261112_0636_redloom', '20261112_0652_redloom',
              '20261112_0709_redloom']
RDMA_MULTI = ['20261112_0607_coll2f', '20261112_0623_coll2f', '20261112_0640_coll2f', '20261112_0656_coll2f',
              '20261112_0713_coll2f']
BIG = (1048576, 4194304, 16777216)
os.makedirs(OUT, exist_ok=True)
n = 0


def link(d, prefix):
    global n
    fs = glob.glob(f'{d}/{prefix}.*') + glob.glob(f'{d}/{prefix.replace("_2_", "_2_retry_", 1)}.*')
    for f in fs:
        dst = os.path.join(OUT, os.path.basename(f))
        if os.path.lexists(dst):
            os.remove(dst)
        os.symlink(os.path.abspath(f), dst)
        n += 1
    return len(fs)


for c in ('ag', 'a2a', 'bc'):
    for s in P.SIZES:
        for v in (('stepfid_2', 'stepfidst_2') if c == 'bc' else ('stepfid_2',)):
            assert link('20261111_2010_lstep', f'{v}_{c}_{s}'), (c, s, v)
        assert link('20261111_2023_coll2f', f'hoststepf_{c}_{s}'), (c, s)
for c in ('rs', 'ar_ring'):
    for s in P.SIZES:
        if s in BIG:
            for sysname, dirs, v in (('loom', LOOM_MULTI, 'stepfid_2'), ('rdma', RDMA_MULTI, 'hoststepf')):
                vals = [(P.med([d], v, c, s), d) for d in dirs]
                m = statistics.median(x for x, _ in vals)
                d = [d for x, d in vals if x == m][0]
                assert link(d, f'{v}_{c}_{s}')
                print(f'{c} {s // 1048576} MiB {sysname}: starts {" ".join(f"{x:.1f}" for x, _ in vals)} -> median {m:.1f} = {d}')
        else:
            assert link('20261111_2019_redloom', f'stepfid_2_{c}_{s}'), (c, s)
            assert link('20261111_2023_coll2f', f'hoststepf_{c}_{s}'), (c, s)
for f in ('bench_env.log', 'binaries.md5'):
    for d in ('20261111_2010_lstep', '20261111_2023_coll2f'):
        dst = os.path.join(OUT, f'{d}.{f}')
        if not os.path.lexists(dst):
            os.symlink(os.path.abspath(f'{d}/{f}'), dst)
print(f'{OUT}: {n} links')
