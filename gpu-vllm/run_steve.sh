#!/usr/bin/env bash
# Stock GPU stack on steve's H200 NVL (driver 595.71.05, CUDA 13.2): does it work, and what does it use from the
# hardware? Runs ON steve (shared GPU: small models, low memory fractions, short runs). From clara:
#   ssh steve.dos.cit.tum.de bash ~/loom-experiments/gpu-vllm/run_steve.sh [hello|offline|serve|all]
# Images already on steve: nvidia/cuda:12.8.0-cudnn-devel-ubuntu24.04, vllm/vllm-openai:v0.30.0 (official).
# Results: ~/loom-experiments/gpu-vllm/<time>_steve/ (summary.txt).
set -u
PART=${1:-all}
D=$HOME/loom-experiments/gpu-vllm; OUT=$D/$(date -u +%Y%m%d_%H%M%S)_steve; mkdir -p $OUT
exec > >(tee $OUT/run.log) 2>&1
CUDA_IMG=nvidia/cuda:12.8.0-cudnn-devel-ubuntu24.04; VLLM_IMG=vllm/vllm-openai:v0.30.0
HF=/tmp/hvub-hf; mkdir -p $HF                         # model cache on steve's local disk
SMALL=Qwen/Qwen2.5-0.5B-Instruct; BIG=Qwen/Qwen2.5-7B-Instruct; PORT=18000; NAME=hvub-vllm-serve
GPU="--device nvidia.com/gpu=all"
S=$OUT/summary.txt
sum() { echo "$*" | tee -a $S; }
irqs() { grep -E 'nvidia' /proc/interrupts | awk '{s=0; for (i=2; i<=NF; i++) if ($i ~ /^[0-9]+$/) s+=$i; print $1, s}'; }
cleanup() { docker rm -f $NAME > /dev/null 2>&1; }
trap cleanup EXIT

sum "== $(date -u +%T) steve: $(nvidia-smi --query-gpu=name,driver_version,memory.used,memory.total,utilization.gpu --format=csv,noheader)"
nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv,noheader | sed 's/^/  other GPU process: /' | tee -a $S
irqs > $OUT/irq_before.txt
sudo dmesg | tail -1 > $OUT/dmesg_mark.txt

if [ $PART = all ] || [ $PART = hello ]; then
    sum "== $(date -u +%T) CUDA hello world + host-facing features"
    docker run --rm --name hvub-hello $GPU -v $D:/work -w /work $CUDA_IMG \
        bash -c "nvcc -O2 -arch=sm_90 hello.cu -o /work/$(basename $OUT)/hello.bin 2>&1 | tail -3; /work/$(basename $OUT)/hello.bin" > $OUT/hello.log 2>&1
    grep -vE '^(=+|== CUDA ==|CUDA Version|Container image|This container|By pulling|https://|A copy of|)$|^(Container image|This container|By pulling|https://|A copy of|CUDA Version)' $OUT/hello.log | sed 's/^/  /' | tee -a $S
fi

if [ $PART = all ] || [ $PART = offline ]; then
    sum "== $(date -u +%T) vLLM offline generation ($SMALL, gpu_memory_utilization 0.2)"
    cat > $OUT/offline.py <<EOF
import time
from vllm import LLM, SamplingParams
llm = LLM(model="$SMALL", gpu_memory_utilization=0.2, max_model_len=4096)
prompts = ["Explain what a PCIe BAR is in one sentence.", "Write a haiku about a GPU in a remote server.",
           "What is 17 * 23? Answer with the number only.", "Name three uses of DMA."] * 16
t = time.time(); outs = llm.generate(prompts, SamplingParams(max_tokens=96, temperature=0)); dt = time.time() - t
ntok = sum(len(o.outputs[0].token_ids) for o in outs)
for o in outs[:4]: print("PROMPT:", o.prompt, "\nOUTPUT:", o.outputs[0].text.strip()[:300].replace("\n", " "))
print(f"OFFLINE DONE: {len(outs)} prompts, {ntok} tokens in {dt:.2f} s = {ntok / dt:.0f} tok/s")
EOF
    docker run --rm --name hvub-vllm-offline $GPU --ipc=host -v $HF:/root/.cache/huggingface -v $OUT:/out \
        --entrypoint python3 $VLLM_IMG /out/offline.py > $OUT/offline.log 2>&1
    grep -E '^(PROMPT|OUTPUT)|OFFLINE DONE|Error|error' $OUT/offline.log | grep -v "^INFO" | head -14 | sed 's/^/  /' | tee -a $S
fi

if [ $PART = all ] || [ $PART = serve ]; then
    sum "== $(date -u +%T) vLLM server ($BIG, OpenAI API on 127.0.0.1:$PORT, gpu_memory_utilization 0.3)"
    docker run -d --name $NAME $GPU --ipc=host --network host -v $HF:/root/.cache/huggingface $VLLM_IMG \
        --model $BIG --host 127.0.0.1 --port $PORT --gpu-memory-utilization 0.3 --max-model-len 8192 > /dev/null
    for i in $(seq 1 180); do curl -sf http://127.0.0.1:$PORT/health > /dev/null && break; sleep 5
        docker ps -q -f name=$NAME | grep -q . || break; done
    docker logs $NAME > $OUT/serve.log 2>&1
    if curl -sf http://127.0.0.1:$PORT/health > /dev/null; then
        sum "  server up after $((i * 5)) s"
        nvidia-smi -q | grep -A3 'BAR1 Memory Usage' | tr -s ' ' | tr '\n' ' ' | sed 's/^/  /' | tee -a $S; echo | tee -a $S
        # app 1: chat
        curl -s http://127.0.0.1:$PORT/v1/chat/completions -H 'Content-Type: application/json' -d "{\"model\":\"$BIG\",
            \"messages\":[{\"role\":\"system\",\"content\":\"You are a concise assistant.\"},{\"role\":\"user\",\"content\":\"In two sentences, why would someone attach a GPU to a different server over a PCIe switch?\"}],
            \"max_tokens\":120,\"temperature\":0}" > $OUT/app_chat.json
        sum "  app chat: $(python3 -c "import json,sys; r=json.load(open('$OUT/app_chat.json')); print(r['choices'][0]['message']['content'][:300].replace(chr(10),' '))" 2>&1)"
        # app 2: streaming
        curl -sN http://127.0.0.1:$PORT/v1/chat/completions -H 'Content-Type: application/json' -d "{\"model\":\"$BIG\",
            \"messages\":[{\"role\":\"user\",\"content\":\"Count from 1 to 20.\"}],\"max_tokens\":80,\"stream\":true}" > $OUT/app_stream.txt
        sum "  app streaming: $(grep -c '^data: {' $OUT/app_stream.txt) chunks, ends with [DONE]: $(grep -c 'data: \[DONE\]' $OUT/app_stream.txt)"
        # app 3: structured output (JSON schema)
        curl -s http://127.0.0.1:$PORT/v1/chat/completions -H 'Content-Type: application/json' -d "{\"model\":\"$BIG\",
            \"messages\":[{\"role\":\"user\",\"content\":\"Describe the NVIDIA H200 GPU as JSON.\"}],\"max_tokens\":150,\"temperature\":0,
            \"response_format\":{\"type\":\"json_schema\",\"json_schema\":{\"name\":\"gpu\",\"schema\":{\"type\":\"object\",
            \"properties\":{\"name\":{\"type\":\"string\"},\"memory_gb\":{\"type\":\"integer\"},\"vendor\":{\"type\":\"string\"}},
            \"required\":[\"name\",\"memory_gb\",\"vendor\"]}}}}" > $OUT/app_json.json
        sum "  app structured output: $(python3 -c "import json; c=json.load(open('$OUT/app_json.json'))['choices'][0]['message']['content']; print('valid JSON', json.loads(c))" 2>&1 | head -c 300)"
        # app 4: serving benchmark (100 prompts, 512 in / 128 out, 16 concurrent)
        docker run --rm --name hvub-vllm-bench --network host -v $HF:/root/.cache/huggingface --entrypoint vllm $VLLM_IMG \
            bench serve --backend vllm --model $BIG --base-url http://127.0.0.1:$PORT --dataset-name random \
            --random-input-len 512 --random-output-len 128 --num-prompts 100 --max-concurrency 16 > $OUT/bench.log 2>&1
        grep -E 'Successful requests|Benchmark duration|Output token throughput|Mean TTFT|Mean TPOT|Failed' $OUT/bench.log | sed 's/^/  bench /' | tee -a $S
    else
        sum "  SERVE FAILED (see serve.log):"; grep -iE 'error|exception' $OUT/serve.log | tail -5 | sed 's/^/    /' | tee -a $S
    fi
    docker rm -f $NAME > /dev/null 2>&1
fi

irqs > $OUT/irq_after.txt
sum "== interrupts per nvidia MSI-X vector during the run:"
join $OUT/irq_before.txt $OUT/irq_after.txt | awk '{printf "  IRQ %s +%d\n", $1, $3 - $2}' | tee -a $S
sum "== kernel messages (Xid, NVRM errors) during the run: $(sudo dmesg | sed -n "/$(sed 's/[][\/.*^$]/\\&/g' $OUT/dmesg_mark.txt)/,\$p" | tail -n +2 | grep -ciE 'Xid|NVRM.*(error|fail)')"
sum "STEVE GPU DONE $(date -u +%T) ($OUT)"
