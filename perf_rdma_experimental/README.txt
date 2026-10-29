Experimental perf_rdma source (2026-09-28). NOT for the repo - the owner does
not want these committed. src/ replaces Coyote/examples/09_perf_rdma/sw/src
temporarily to build; restore with `git checkout -- examples/09_perf_rdma`.

On top of the pushed PERF_RDMA_BIDIR (d85b08f4, 1ac6c5f8), this adds:
  PERF_RDMA_REPS=N    writes posted per timed run (default 32; 32 x 4 MiB
                      bidir is LOSSY - use 8)
  PERF_RDMA_ONEWAY=1  server times the client's writes landing, writes
                      nothing back (one QP, one direction per instance)
  PERF_RDMA_2QP=1     a second QP in the same process (BROKEN: the second
                      QP's packets are PSN-dropped - see memory)

The binaries built from this are currently on both hosts
(sw/build/test client md5 1430e3fd, sw/build_server/test server 32b3dcb3);
amy's sw/build (client) was created for these experiments.
