#!/usr/bin/env bash
# Builds bin/proto-replay against the ns-3 libraries of astra-sim-fresh (the sim session's build, read only),
# with LoomReplay's compile and link flags (cmake-cache/compile_commands.json, scratch_LoomReplay link.txt).
set -euo pipefail
N=/scratch/harshanavkis/loom-proj/astra-sim-fresh/extern/network_backend/ns-3
CXX=/nix/store/c7c0yarb87cv4jxlyr02dxryrlmyi232-gcc-wrapper-15.2.0/bin/g++
D=$(cd "$(dirname "$0")" && pwd)
$CXX -DHAVE_BOOST -DHAVE_BOOST_UNITS -DNS3_ASSERT_ENABLE -DNS3_BUILD_PROFILE_DEBUG -DNS3_LOG_ENABLE -DNS3_MPI \
  -DPROJECT_SOURCE_PATH=\"$N\" -D__LINUX__ -I$N/build/include -I/nix/store/08r23s78iw2v38jj4z4hink4i37wy8xl-boost-1.89.0-dev/include \
  -I$N/scratch -Os -g -DNDEBUG -std=c++20 -fPIE -fno-semantic-interposition -Wall -O0 \
  -o $D/bin/proto-replay.o -c $D/src/proto-replay.cc
L=$N/build/lib64
$CXX -Os -g -DNDEBUG $D/bin/proto-replay.o -o $D/bin/proto-replay -L$L -Wl,-rpath,$L -Wl,--no-as-needed \
  $L/libns3.42-applications-default.so $L/libns3.42-csma-default.so $L/libns3.42-point-to-point-default.so -Wl,--as-needed \
  $L/libns3.42-internet-default.so $L/libns3.42-bridge-default.so $L/libns3.42-traffic-control-default.so \
  $L/libns3.42-mpi-default.so /nix/store/2vhbwyyrh59hhhvcr5hy9j9jjcczxnxi-openmpi-5.0.10/lib/libmpi.so \
  $L/libns3.42-network-default.so $L/libns3.42-stats-default.so $L/libns3.42-core-default.so -Wl,--no-as-needed -Wl,--as-needed
echo built $D/bin/proto-replay
