"""Replay the original RTL and the fix against the same testbench."""
import csv
from pathlib import Path
import subprocess

BASE = '96b4c6da49a0b3f4101a5ab0e490f816d90013d0'
RTL = 'rtl/seq_det_10110.sv'
build = Path('build')
out = Path('results')
build.mkdir(exist_ok=True)
out.mkdir(exist_ok=True)
old = build/'original.sv'
old.write_bytes(subprocess.check_output(['git','show',f'{BASE}:{RTL}']))

def simulate(name, source):
    obj = build/name
    trace = build/(name+'.csv')
    cmd = ['verilator','--binary','--trace','--timing','-j','4','-Wno-fatal',
           '--top-module','tb_seq_det_10110','--Mdir',str(obj),str(source),'tb/tb_seq_det_10110.sv']
    cmd.append('--assert' if name=='fixed' else '--no-assert')
    with (build/(name+'-build.log')).open('w') as log:
        subprocess.run(cmd,stdout=log,stderr=subprocess.STDOUT,check=True)
    proc = subprocess.run([obj/'Vtb_seq_det_10110',f'+csv={trace}',f'+vcd=build/{name}.vcd'],
                          text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    (build/(name+'.log')).write_text(proc.stdout)
    with trace.open() as f:
        rows = [{k:int(v) for k,v in row.items()} for row in csv.DictReader(f)]
    assert len(rows)==4152, len(rows)
    errors = [r for r in rows if r['mealy']!=r['expected_mealy'] or r['moore']!=r['expected_moore']]
    if name=='original':
        assert proc.returncode and errors and errors[0]['test']==2 and errors[0]['accepted']==9
    else:
        assert proc.returncode==0 and not errors, proc.stdout
    print(f'{name}: {len(rows)} sampled clocks, {len(errors)} mismatches')
    return rows

before=simulate('original',old)
after=simulate('fixed',RTL)
assert [(r['din'],r['valid'],r['mode']) for r in before]==[(r['din'],r['valid'],r['mode']) for r in after]

def write_csv(path,rows):
    with path.open('w',newline='') as f:
        w=csv.DictWriter(f,fieldnames=rows[0])
        w.writeheader()
        w.writerows(rows)

summary=[]
for label,rows in [('original',before),('fixed',after)]:
    for test in range(6):
        case=[r for r in rows if r['test']==test]
        summary.append(dict(rtl=label,test=test,samples=len(case),accepted=case[-1]['accepted'],
                            mealy_hits=sum(r['mealy'] for r in case),
                            mealy_errors=sum(r['mealy']!=r['expected_mealy'] for r in case),
                            moore_errors=sum(r['moore']!=r['expected_moore'] for r in case)))
write_csv(out/'summary.csv',summary)
example=[dict(**r,fixed_moore=b['moore']) for r,b in zip(before,after) if r['test']==2]
write_csv(out/'mode-switch.csv',example)

# Render the sampled levels directly from the two simulations.
def figure(title):
    return ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 800 360">',
            '<rect width="800" height="360" fill="white"/><g font-family="sans-serif" fill="#213344">',
            f'<text x="20" y="35" font-size="22">{title}</text>']

def save(name,svg):
    (out/name).write_text('\n'.join(svg+['</g></svg>']))

svg=figure('Changing mode after a match: extra Moore detection')
for lane,(field,label) in enumerate([('din','Input bit'),('valid','Input valid'),('mode','Overlap enable'),
                                      ('expected_moore','Expected Moore'),('moore','Original Moore'),
                                      ('fixed_moore','Revised Moore')]):
    low=108+lane*35
    path=[]
    for i,r in enumerate(example):
        y=low-15*r[field]
        path.append((f'M180 {y}' if i==0 else f'V{y}')+f'H{180+(i+1)*53}')
    svg.extend([f'<text x="18" y="{low}">{label}</text>',
                f'<path d="{" ".join(path)}" fill="none" stroke="#186b70" stroke-width="3"/>'])
for i,r in enumerate(example):
    svg.append(f'<text x="{180+i*53}" y="70">{r["time_ns"]}</text>')
svg.extend(['<text x="18" y="70">Sample (ns)</text>',
            '<path d="M710 79v222" stroke="#a23924" stroke-dasharray="4 4"/>',
            '<text x="20" y="332">394 ns: match with overlap off.   404 ns: mode changes during a gap.   454 ns: false hit.</text>'])
save('mode-switch.svg',svg)

svg=figure('Detections on the same 13 accepted bits')
for test,color,label in [(1,'#146e76','Overlap enabled'),(0,'#ab472b','Overlap disabled')]:
    case=[r for r in after if r['test']==test and r['valid']]
    hits=0
    path=['M115 270']
    for r in case:
        hits+=r['mealy']
        path.append(f'H{115+45*r["accepted"]}V{270-52*hits}')
    svg.append(f'<path d="{" ".join(path)}" fill="none" stroke="{color}" stroke-width="3"/>')
    svg.append(f'<text x="140" y="{63 if test else 88}" fill="{color}">{label}: {hits} matches</text>')
for i in range(14):
    svg.append(f'<text x="{115+i*45}" y="298" text-anchor="middle">{i}</text>')
for n in range(4):
    svg.append(f'<text x="93" y="{275-52*n}">{n}</text>')
svg.append('<text x="15" y="104">Matches</text><text x="315" y="335">Accepted input bits</text>')
save('matches.svg',svg)
