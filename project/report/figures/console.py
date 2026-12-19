from PIL import Image, ImageDraw, ImageFont
import json, sys
F='/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf'
FB='/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
def render(lines, title, out, width_chars=None, hl=()):
    f=ImageFont.truetype(F,15); ft=ImageFont.truetype(FB,14)
    w=max(len(l) for l in lines) if width_chars is None else width_chars
    cw=9; lh=20; pad=16
    W=max(560,w*cw+2*pad); H=len(lines)*lh+2*pad+30
    im=Image.new('RGB',(W,H),'#0c0c0c'); d=ImageDraw.Draw(im)
    d.rectangle([0,0,W,30],fill='#2b2b2b'); d.text((12,7),title,font=ft,fill='#dddddd')
    for i,l in enumerate(lines):
        c='#cccccc'
        if any(k in l for k in hl): c='#6ee07a'
        d.text((pad,30+pad+i*lh),l,font=f,fill=c)
    im.save(out)
P='/home/user/elct918/project/'
U='/mnt/user-data/uploads/project/'
O='/tmp/work/con/'
HL=('PASS','0 mismatches','met','top1','top5','ok ')
# Task 1 summary
s=json.load(open(P+'elct918_task1/elct918/build/task1_summary.json'))
L=[f'n_images   : {s["n_images"]}', f'acc_width  : {s["acc_width"]} bits ({s["acc_mode"]})',
   f'float_top1 : {s["float_top1"]} %    float_top5 : {s["float_top5"]} %',
   f'quant_top1 : {s["quant_top1"]} %    quant_top5 : {s["quant_top5"]} %','',
   'layer  stride pad w_frac x_frac shift out_shift pe_peak bias_corr']
for l in s['layers']:
    L.append(f'{l["name"]:6} {l["stride"]:>6} {l["pad"]:>3} {l["w_frac"]:>6} {l["x_frac"]:>6} {l["shift"]:>5} {l["out_shift"]:>9} {l["pe_peak"]:>7} {l["bias_corr"]:>9.1f}')
render(L,'elct918_task1\\elct918\\build\\task1_summary.json  (Task 1 output, 100 images)',O+'task1_summary.png',hl=('top1',))
# layer sqnr
q=json.load(open(P+'elct918_task1/elct918/build/layer_sqnr.json'))
L=['layer  shift  SQNR (dB)  PE wraps/100 img  max psum  saturations']
for k,v in q.items(): L.append(f'{k:6} {v["shift"]:>5} {v["sqnr_db"]:>10.1f} {v["pe_wraps_100img"]:>17} {v["max_psum"]:>9} {v["requant_saturations"]:>12}')
render(L,'elct918_task1\\elct918\\build\\layer_sqnr.json  (layer_sqnr.py, real weights, 100 images)',O+'task1_sqnr.png')
# layer config
L=open(P+'elct918_task1/elct918/build/layer_config.txt').read().strip().splitlines()
render(L,'elct918_task1\\elct918\\build\\layer_config.txt  (hardware constants exported for the RTL)',O+'task1_layer_config.png')
# mapping plan
L=open('/tmp/work/mapping.txt').read().rstrip().splitlines()
L=[l[:126] for l in L[:17]]
render(L,'python elct918_day2\\mapping_plan.py  (Task 2 plan)',O+'task2_mapping_plan.png')
# Level A results
L=open(U+'elct918_day3/results_level_a.txt').read().strip().splitlines()
L2=[L[0]]
for l in L[1:]:
    a,b=l.split('|',1); L2.append(a.strip()+'  | '+b.split('(')[0].strip().replace('conv output : ',''))
render(L2,'elct918_day3\\results_level_a.txt  (Verilator, 5 images x 5 layers)',O+'levelA_verilator.png',hl=('PASS',))
# xsim conv3
L=open(U+'elct918_day3/sim/xsim.log').read().splitlines()
i=L.index('run -all'); L=L[i:i+11]
render(L,'elct918_day3\\sim\\xsim.log  (Vivado xsim 2020.1, real conv3, 15 Dec)',O+'levelA_xsim_conv3.png',hl=('PASS','0 mismatches'))
# link
L=open(U+'level_b/sim/xsim.log').read().splitlines()
i=L.index('run -all'); L=L[i:i+10]
render(L,'level_b\\sim\\xsim.log  (Vivado xsim 2020.1, run_link.bat stride4, 16 Dec)',O+'levelB_link_pass.png',hl=('PASS','ok '))
# util/timing
u=open(P+'report/final_util.rpt').read().splitlines()
L=['+----------------------------+-------+-------+-----------+-------+','|          Site Type         |  Used | Fixed | Available | Util% |','+----------------------------+-------+-------+-----------+-------+']
import re
for l in u:
    if re.match(r'\| (Slice LUTs|  LUT as Logic|  LUT as Memory|Slice Registers|Block RAM Tile|DSPs|Bonded IOB) ',l): L.append(l)
L.append('+----------------------------+-------+-------+-----------+-------+')
render(L,'report\\final_util.rpt  (Vivado 2020.1, routed, final build 18 Dec)',O+'vivado_util_final.png')
t=open(P+'report/final_timing.rpt').read().splitlines()
L=[t[128][:96],t[129][:96],t[130][:96],'',t[133]]
render(L,'report\\final_timing.rpt  (Design Timing Summary, final build 18 Dec)',O+'vivado_timing_final.png',hl=('met',))
print('ok')
