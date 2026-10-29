/* proto-replay: runs the prototype's microbenchmark / dispatch / collective patterns on the NIC model
 * (HOST_IF_MODE nic, the model's own host interaction; Loom = NIC_PUSH). A copy of the sim session's
 * scratch/loom-replay.cc (unchanged there), generalised to several flows in both directions:
 *
 *   proto-replay <ns-3 config> <run file> <out file>
 *
 * Run file, one flow per line (times in ns):
 *   flow <id> <src> <dst> <qp> <n> <bytes> <signal 0|1> <flush 0|1> <sq> start <t>
 *   flow <id> <src> <dst> <qp> <n> <bytes> <signal 0|1> <flush 0|1> <sq> after <flow id>
 * A flow posts n writes of <bytes> from src to dst on its QP, back to back (posting costs nothing, as in the
 * model), then (signal 1) an 8 B write behind them: at once, or (flush 1) once every data write has completed.
 * sq > 0: a post waits while sq writes of the flow are outstanding (a completion frees a slot), as the
 * prototype's RDMA tools post; Loom (push) has no completions, so its flows use sq 0. "after F": the flow starts
 * when flow F is done at its receiver (F's signal seen, or, without a signal, F's last write seen).
 * Out file, one line per flow:
 *   flow <id> <start> <posted> <last_data_seen> <signal_seen> <all_completions> <sender_out>   (ns, -1 = n/a)
 * posted: the last post (the signal's, if any) was issued; sender_out: the poster's last store / doorbell has
 * left it over PCIe (push: the source may be reused). */
#include "common.h"
#include <ns3/pcie-fabric.h>
#include <ns3/rdma-hw.h>
#include <algorithm>
#include <sstream>

using namespace ns3;

static const uint64_t K = 1000000ull, SIGK = K - 1;

struct Flow {
	uint32_t id, src, dst, qpi, sq;
	uint64_t n, bytes;
	bool signal, flush;
	int64_t t0 = -1;
	int after = -1;
	Ptr<RdmaHw> hw;
	Ptr<RdmaQueuePair> qp;
	uint64_t posted = 0, cqes = 0, seen = 0;
	bool sigPosted = false, started = false, done = false;
	int64_t tStart = -1, tPosted = -1, tLast = -1, tSig = -1, tCqe = -1;
};
static std::vector<Flow> g_f;

static Flow *ByQp(Ptr<RdmaQueuePair> qp){
	for (auto &f : g_f)
		if (f.qp == qp)
			return &f;
	return nullptr;
}

static void Pump(Flow &f){
	if (!f.started)
		return;
	int64_t now = Simulator::Now().GetNanoSeconds();
	auto room = [&f](){ return f.sq == 0 || f.posted + f.sigPosted - f.cqes < f.sq; };
	while (f.posted < f.n && room()){
		f.hw->NicPost(f.qp, f.bytes, false, f.id * K + f.posted);
		f.hw->NicRing(f.qp);
		f.posted++;
		if (f.posted == f.n && !f.signal)
			f.tPosted = now;
	}
	if (f.posted == f.n && f.signal && !f.sigPosted && room() && (!f.flush || f.cqes >= f.n)){
		f.hw->NicPost(f.qp, 8, false, f.id * K + SIGK);
		f.hw->NicRing(f.qp);
		f.sigPosted = true;
		f.tPosted = now;
	}
}

static void Start(Flow &f){
	f.started = true;
	f.tStart = Simulator::Now().GetNanoSeconds();
	Pump(f);
}

static void Done(Flow &f){
	if (f.done)
		return;
	f.done = true;
	for (auto &g : g_f)
		if (g.after == (int)f.id && !g.started)
			Start(g);
}

static void OnCqe(Ptr<RdmaQueuePair> qp, uint64_t wqe, uint64_t id){
	Flow *f = ByQp(qp);
	if (!f)
		return;
	f->cqes = std::max(f->cqes, wqe + 1);
	if (f->cqes == f->n + (f->signal ? 1 : 0))
		f->tCqe = Simulator::Now().GetNanoSeconds();
	Pump(*f);
}

static void OnRx(uint32_t src, uint32_t dst, uint16_t sport, uint64_t id, bool atomic){
	uint32_t fid = id / K;
	uint64_t k = id % K;
	for (auto &f : g_f){
		if (f.id != fid)
			continue;
		int64_t now = Simulator::Now().GetNanoSeconds();
		if (k == SIGK){
			f.tSig = now;
			Done(f);
		}else{
			f.seen++;
			f.tLast = std::max(f.tLast, now);
			if (!f.signal && f.seen == f.n)
				Done(f);
		}
	}
}

int main(int argc, char *argv[]){
	if (argc != 4){
		std::cerr << "usage: proto-replay <ns-3 config> <run file> <out file>\n";
		return 1;
	}
	std::ifstream rf(argv[2]);
	std::string line;
	while (std::getline(rf, line)){
		std::istringstream is(line);
		std::string k, when;
		if (!(is >> k) || k[0] == '#')
			continue;
		if (k != "flow"){
			std::cerr << "bad run file key " << k << "\n";
			return 1;
		}
		Flow f;
		int sig, fl;
		is >> f.id >> f.src >> f.dst >> f.qpi >> f.n >> f.bytes >> sig >> fl >> f.sq >> when;
		f.signal = sig;
		f.flush = fl;
		if (when == "start")
			is >> f.t0;
		else if (when == "after")
			is >> f.after;
		else{
			std::cerr << "bad flow line: " << line << "\n";
			return 1;
		}
		g_f.push_back(f);
	}
	if (!ReadConf(argv[1]))
		return 1;
	if (g_hostIf.mode != HostIfConfig::NIC){
		std::cerr << "proto-replay needs HOST_IF_MODE nic\n";
		return 1;
	}
	SetConfig();
	if (!SetupNetwork([](FILE *, Ptr<RdmaQueuePair>){}))
		return 1;
	RdmaHw::s_nicCqe = OnCqe;
	RdmaHw::s_nicRx = OnRx;
	for (auto &f : g_f){
		f.hw = n.Get(f.src)->GetObject<RdmaDriver>()->m_rdma;
		f.qp = f.hw->NicQp(f.dst, serverAddress[f.src], serverAddress[f.dst], f.qpi);
	}
	for (size_t i = 0; i < g_f.size(); i++)
		if (g_f[i].t0 >= 0)
			Simulator::Schedule(NanoSeconds(g_f[i].t0), [i](){ Start(g_f[i]); });
	Simulator::Stop(Seconds(1));
	Simulator::Run();

	FILE *out = fopen(argv[3], "w");
	for (auto &f : g_f)
		fprintf(out, "flow %u %ld %ld %ld %ld %ld %ld\n", f.id, f.tStart, f.tPosted, f.tLast, f.tSig, f.tCqe,
			(int64_t)f.qp->nic_out.GetNanoSeconds());
	fclose(out);
	Simulator::Destroy();
	return 0;
}
