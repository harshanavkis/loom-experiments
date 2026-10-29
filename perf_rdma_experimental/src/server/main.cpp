/**
 * This file is part of the Coyote <https://github.com/fpgasystems/Coyote>
 *
 * MIT Licence
 * Copyright (c) 2021-2025, Systems Group, ETH Zurich
 * All rights reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:

 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.

 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

#include <iostream>
#include <chrono>
#include <memory>
#include <cstdlib>

// External library for easier parsing of CLI arguments by the executable
#include <boost/program_options.hpp>

// Coyote-specific includes
#include <coyote/cThread.hpp>
#include <constants.hpp>

constexpr bool const IS_CLIENT = false;

// Note, how the Coyote thread is passed by reference; to avoid creating a copy of 
// the thread object which can lead to undefined behaviour and bugs. 
void run_bench(
    coyote::cThread &coyote_thread, coyote::rdmaSg &sg, 
    int *mem, uint transfers, uint n_runs, bool operation,
    coyote::cThread *out_thread_p = nullptr     // PERF_RDMA_2QP: the QP we write back on
) {
    // we transmit on the second QP when there is one
    coyote::cThread &out_thread = out_thread_p ? *out_thread_p : coyote_thread;
    // When writing, the server asserts the written payload is correct (which the client sets)
    // When reading, the client asserts the read payload is correct (which the server sets)
    for (int i = 0; i < sg.len / sizeof(int); i++) {
        mem[i] = operation ? 0 : i;        
    }

    for (int i = 0; i < n_runs; i++) {
        // Clear previous completion flags and sync with client
        coyote_thread.clearCompleted();
        if (out_thread_p) out_thread_p->clearCompleted();
        coyote_thread.connSync(IS_CLIENT);

        // For writes, wait until client has written the targer number of messages; then write them back
        if (operation && getenv("PERF_RDMA_ONEWAY")) {
            // PERF_RDMA_ONEWAY=1: one QP, one direction. Time the client's
            // writes landing here and write nothing back. Run one instance
            // per direction (server on each host) to get two QPs carrying
            // one direction each, in separate processes.
            const auto t0 = std::chrono::steady_clock::now();
            while (coyote_thread.checkCompleted(coyote::CoyoteOper::LOCAL_WRITE) != transfers) {}
            const double us = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t0).count();
            std::cout << "oneway server: " << transfers << " x " << sg.len << " B landed in " << us
                      << " us (" << (double) transfers * sg.len / us / 1e3 << " GB/s)" << std::endl;
        } else if (operation) {
            // PERF_RDMA_BIDIR=1: write back IMMEDIATELY, without waiting for the
            // client's writes to land, so both sides transmit at the same time
            // (a test of the stack under bidirectional traffic; the echoed
            // payload is then not meaningful and the client does not check it)
            const bool bidir = getenv("PERF_RDMA_BIDIR") != nullptr;
            // with two QPs we transmit on the second one; incoming stays on the first
            if (bidir) {
                // Time both directions from the moment the writes are posted:
                // the incoming ones landing here, and our own being acked
                const auto t0 = std::chrono::steady_clock::now();
                for (int i = 0; i < transfers; i++) {
                    out_thread.invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
                }
                bool in_done = false, out_done = false;
                double t_in = 0, t_out = 0;
                while (!(in_done && out_done)) {
                    const double now = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t0).count();
                    if (!in_done  && coyote_thread.checkCompleted(coyote::CoyoteOper::LOCAL_WRITE) >= transfers)       { in_done = true;  t_in = now; }
                    if (!out_done && out_thread.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE) >= transfers) { out_done = true; t_out = now; }
                    if (now > 3e6) {
                        std::cout << "bidir server: TIMEOUT after 3 s: LOCAL_WRITE completed " << coyote_thread.checkCompleted(coyote::CoyoteOper::LOCAL_WRITE)
                                  << ", REMOTE_RDMA_WRITE completed " << coyote_thread.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE)
                                  << " of " << transfers << std::endl;
                        break;
                    }
                }
                const double bytes = (double) transfers * sg.len;
                std::cout << "bidir server: " << transfers << " x " << sg.len << " B: incoming landed " << t_in
                          << " us (" << bytes / t_in / 1e3 << " GB/s), outgoing acked " << t_out
                          << " us (" << bytes / t_out / 1e3 << " GB/s)" << std::endl;
            }

            while (coyote_thread.checkCompleted(coyote::CoyoteOper::LOCAL_WRITE) != transfers) {}

            if (!bidir)
                for (int i = 0; i < transfers; i++) {
                    out_thread.invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
                }
        // For reads, the server is completely passive 
        } else { 

        }
    }
    
    // Functional correctness check
    if (operation) {
        for (int i = 0; i < sg.len / sizeof(int); i++) {
            assert(mem[i] == i);                        
        }
    }
}

int main(int argc, char *argv[])  {
    // CLI arguments
    bool operation;
    unsigned int min_size, max_size, n_runs;

    boost::program_options::options_description runtime_options("Coyote Perf RDMA Options");
    runtime_options.add_options()
        ("operation,o", boost::program_options::value<bool>(&operation)->default_value(false), "Benchmark operation: READ(0) or WRITE(1)")
        ("runs,r", boost::program_options::value<unsigned int>(&n_runs)->default_value(N_RUNS_DEFAULT), "Number of times to repeat the test")
        ("min_size,x", boost::program_options::value<unsigned int>(&min_size)->default_value(MIN_TRANSFER_SIZE_DEFAULT), "Starting (minimum) transfer size")
        ("max_size,X", boost::program_options::value<unsigned int>(&max_size)->default_value(MAX_TRANSFER_SIZE_DEFAULT), "Ending (maximum) transfer size");
    boost::program_options::variables_map command_line_arguments;
    boost::program_options::store(boost::program_options::parse_command_line(argc, argv, runtime_options), command_line_arguments);
    boost::program_options::notify(command_line_arguments);

    // PERF_RDMA_REPS: transfers posted back-to-back per timed run. The
    // default 32 x 4 MiB per direction with no flow control (this example has
    // no ACK window, and the CMAC has no PAUSE) overruns the receive path in
    // bidirectional mode: measured PSN drops and 192 retransmissions. A
    // smaller number finds an operating point where the ONE-QP control is
    // loss-free, which is what the two-QP comparison needs.
    unsigned int reps = N_THROUGHPUT_REPS;
    if (const char *e = getenv("PERF_RDMA_REPS")) reps = (unsigned) strtoul(e, nullptr, 0);

    HEADER("CLI PARAMETERS:");
    std::cout << "Benchmark operation: " << (operation ? "WRITE" : "READ") << std::endl;
    std::cout << "Number of test runs: " << n_runs << ", transfers per run: " << reps << std::endl;
    std::cout << "Starting transfer size: " << min_size << std::endl;
    std::cout << "Ending transfer size: " << max_size << std::endl << std::endl;

    // Allocate Coyothe threa and set-up RDMA connections, buffer etc.
    // initRDMA is explained in more detail in client/main.cpp
    coyote::cThread coyote_thread(DEFAULT_VFPGA_ID, getpid());
    int *mem = (int *) coyote_thread.initRDMA(max_size, coyote::DEF_PORT);

    // PERF_RDMA_2QP=1: the mirror of the client's second QP. The first QP
    // carries the client's writes to us; this one carries ours to them, so
    // neither QP does both directions at once. See client/main.cpp.
    const bool two_qp = getenv("PERF_RDMA_2QP") != nullptr;
    std::unique_ptr<coyote::cThread> qp_out;
    int *mem_out = nullptr;
    if (two_qp) {
        qp_out = std::make_unique<coyote::cThread>(DEFAULT_VFPGA_ID, getpid());
        mem_out = (int *) qp_out->initRDMA(max_size, coyote::DEF_PORT + 1);
        if (!mem_out) { throw std::runtime_error("Could not allocate the second QP's memory"); }
        for (int i = 0; i < max_size / sizeof(int); i++) mem_out[i] = i;
        std::cout << "Two QPs: theirs in on port " << coyote::DEF_PORT
                  << ", ours out on port " << (coyote::DEF_PORT + 1) << std::endl;
    }
    if (!mem) { throw std::runtime_error("Could not allocate memory; exiting..."); }

    // Benchmark sweep; exactly like done in the client code
    HEADER("RDMA BENCHMARK: SERVER");
    unsigned int curr_size = min_size;
    while(curr_size <= max_size) {
        coyote::rdmaSg sg = { .len = curr_size };
        run_bench(coyote_thread, sg, mem, reps, n_runs, operation, qp_out.get());
        run_bench(coyote_thread, sg, mem, N_LATENCY_REPS, n_runs, operation, qp_out.get());
        curr_size *= 2;
    }

    // Final sync and exit
    coyote_thread.connSync(IS_CLIENT);
    return EXIT_SUCCESS;
}
