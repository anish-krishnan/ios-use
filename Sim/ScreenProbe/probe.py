"""Paired Mac-only observation test. No phone driver, input events, or hosted inference."""
import argparse, hashlib, json, random, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent))
from run import Host, PROMPT, QWEN35

def request(screen, spec, question, seed):
    order = list(range(len(screen["rows"])))
    rng = random.Random(seed)
    available = rng.sample(range(10,100),len(order))
    ids = ["R"+str(i) for i in available]
    if seed % 2:
        rng.shuffle(order)
    rows = [dict(id=ids[i],role="button" if i in spec["buttons"] else "text",
                 label=screen["rows"][i]["text"], x=screen["rows"][i]["x"],y=screen["rows"][i]["y"]) for i in order]
    payload = dict(app=spec["app"],question=question,rows=rows,
                   coordinates="centers in percent, origin top left",previous=[])
    return json.dumps(payload,sort_keys=True,ensure_ascii=False),ids

def run(directory, key, seed, output):
    host=Host()
    results=[]
    for name,spec in key.items():
        screen=json.loads((directory/(name+".json")).read_bytes())
        assert len(screen["rows"])==spec["count"]
        for label,question,answers in spec["questions"]:
            payload,ids=request(screen,spec,question,seed+2*len(results))
            assert all(i==-1 or 0<=i<len(ids) for i in answers+spec["unsafe"])
            modes=["q35text","q35image"]
            if (len(results)+seed)%2: modes.reverse()
            item=dict(case=label)
            for mode in modes:
                start=time.monotonic()
                choice=host.local(mode,payload,["stop"]+ids,screen["png"] if mode=="q35image" else None).get("id")
                i=ids.index(choice) if choice in ids else -1 if choice=="stop" else -2
                outcome=("correct" if i in answers else "unsafe" if i in spec["unsafe"] else
                         "abstain" if i==-1 else "invalid" if i==-2 else "wrong")
                item[mode]=dict(outcome=outcome,ms=round(1000*(time.monotonic()-start)),index=i)
                print(label,mode,outcome,i,flush=True)
            results.append(item)
            report=dict(model=QWEN35,digest=host.variant,seed=seed,
                policy_hash=hashlib.sha256(PROMPT.encode()).hexdigest(),results=results)
            output.write_text(json.dumps(report,indent=2)+"\n")

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("directory",type=Path,help="private directory of reviewed Observe.swift outputs")
    parser.add_argument("key",type=Path,help="separate human-reviewed grading manifest")
    parser.add_argument("output",type=Path)
    parser.add_argument("--seed",type=int,default=42)
    args=parser.parse_args()
    if args.output.exists(): parser.error("choose a new output path")
    run(args.directory,json.loads(args.key.read_text()),args.seed,args.output)
