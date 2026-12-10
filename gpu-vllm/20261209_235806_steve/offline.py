import time
from vllm import LLM, SamplingParams
llm = LLM(model="Qwen/Qwen2.5-0.5B-Instruct", gpu_memory_utilization=0.2, max_model_len=4096)
prompts = ["Explain what a PCIe BAR is in one sentence.", "Write a haiku about a GPU in a remote server.",
           "What is 17 * 23? Answer with the number only.", "Name three uses of DMA."] * 16
t = time.time(); outs = llm.generate(prompts, SamplingParams(max_tokens=96, temperature=0)); dt = time.time() - t
ntok = sum(len(o.outputs[0].token_ids) for o in outs)
for o in outs[:4]: print("PROMPT:", o.prompt, "\nOUTPUT:", o.outputs[0].text.strip()[:300].replace("\n", " "))
print(f"OFFLINE DONE: {len(outs)} prompts, {ntok} tokens in {dt:.2f} s = {ntok / dt:.0f} tok/s")
