import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch
from PIL import Image
import io
OUT='/home/user/elct918/project/presentation/'
BLUE='#257de0'; ORANGE='#f47230'; AQUA='#00b894'; VIO='#6a4ce2'; INK='#191919'; INK2='#666666'; GRID='#d9d9d9'
plt.rcParams.update({'font.family':'DejaVu Sans'})
def img(fig):
    b=io.BytesIO(); fig.savefig(b,format='png',dpi=100,facecolor='white'); plt.close(fig); b.seek(0); return Image.open(b).convert('RGB')
def stage(name,title,steps,color):
    """steps: list of (label, detail). Each frame adds one card; earlier cards stay."""
    n=len(steps); frames=[]; durs=[]
    rows=n; H=max(5.6,0.66*rows+1.3); W=11
    for k in range(1,n+1):
        fig=plt.figure(figsize=(W,H)); ax=fig.add_axes([0,0,1,1]); ax.set_xlim(0,W); ax.set_ylim(0,H); ax.axis('off')
        ax.text(0.35,H-0.55,title,fontsize=16,weight='bold',color=INK)
        top=H-1.1; h=0.54; gap=0.12
        for i in range(n):
            y=top-(i+1)*(h+gap)+gap
            if i>=k: continue
            cur=(i==k-1)
            ax.add_patch(FancyBboxPatch((0.35,y),0.55,h,boxstyle='round,pad=0,rounding_size=0.25',fc=color if cur else '#9aa5b1',ec='none'))
            ax.text(0.625,y+h/2,str(i+1),ha='center',va='center',color='white',fontsize=14,weight='bold')
            ax.add_patch(FancyBboxPatch((1.05,y),W-1.4,h,boxstyle='round,pad=0,rounding_size=0.08',fc='#eef4fd' if cur else '#f6f7f9',ec=color if cur else 'none',lw=2))
            lab,det=steps[i]
            ax.text(1.2,y+h/2,lab,va='center',fontsize=15,weight='bold',color=INK)
            ax.text(3.95,y+h/2,det,va='center',fontsize=14 if len(det)<=52 else 12.5,color=INK if cur else '#444444',family='DejaVu Sans Mono')
        frames.append(img(fig)); durs.append(1800)
    durs[-1]=4000
    pal=[f.convert('P',palette=Image.ADAPTIVE,colors=64) for f in frames]
    pal[0].save(OUT+name+'.gif',save_all=True,append_images=pal[1:],duration=durs,loop=0)
    frames[-1].save(OUT+name+'_final.png')
S={}
S['stage1_quantize']=('Stage 1 · Quantize: turn one weight and one pixel into integers',[
 ('Float weight','w = 0.37'),
 ('Scale by 2^14','0.37 × 16384 = 6062.08'),
 ('Round','6062  (16-bit integer weight)'),
 ('Scale the pixel','90 × 2^8 = 23040'),
 ('Multiply → 32 bit','6062 × 23040 = 139,668,480'),
 ('Shift right 15','139,668,480 >> 15 = 4262'),
 ('Accumulate in 20 bits','4262 + 3980 + … = 251,300  (16 bits would overflow)'),
 ('Shift + ReLU','251,300 >> 3 = 31,412 → ReLU keeps 31,412'),
 ('Save as golden','chip answer must equal 31,412 ✔'),
],BLUE)
S['stage2_mapping']=('Stage 2 · Mapping: who computes what on the PE array',[
 ('Filter rows','F1 = [1 2 1]   F2 = [0 1 0]   F3 = [1 0 1]'),
 ('Image rows 1–3','I1=[1 2 3 4 5]  I2=[2 2 2 2 2]  I3=[1 0 1 0 1]'),
 ('Image rows 4–5','I4 = [3 1 3 1 3]   I5 = [0 1 0 1 0]'),
 ('Column 1, PE 1','F1 on I1 = [8 12 16]'),
 ('Column 1, PE 2','F2 on I2 = [2 2 2]'),
 ('Column 1, PE 3','F3 on I3 = [2 0 2]'),
 ('Column 1 → out row 1','[8 12 16] + [2 2 2] + [2 0 2] = [12 14 20]'),
 ('Column 2 → out row 2','(I2–I4) [8 8 8] + [0 1 0] + [6 2 6] = [14 11 14]'),
 ('Column 3 → out row 3','(I3–I5) [2 2 2] + [1 3 1] + [0 2 0] = [3 7 3]'),
 ('All in parallel','real chip: 8 × 8 = 64 PEs; big layers run in tiles'),
 ('Stride 4 (conv1)','polyphase: one stride-4 job = 4 stride-1 jobs'),
],ORANGE)
S['stage3_one_pe']=('Stage 3 · One PE: one filter row slides over one image row',[
 ('Load filter (stays)','filter row = [1 2 1]  kept in the PE scratchpad'),
 ('Stream image row','[1 2 3 4 5]  enters one value per cycle'),
 ('Cycle 1','1 × 1 = 1          psum = 1'),
 ('Cycle 2','2 × 2 = 4          psum = 5'),
 ('Cycle 3','1 × 3 = 3          psum = 8   → output 1 = 8'),
 ('Cycles 4–6','1×2 + 2×3 + 1×4    → output 2 = 12'),
 ('Cycles 7–9','1×3 + 2×4 + 1×5    → output 3 = 16'),
 ('PE output','[8 12 16]'),
 ('Number sizes','16-bit inputs, 32-bit product >> shift, 16-bit psum'),
 ('Why 16 bits is OK','one PE adds only 3–11 products; big sums use 20 bits'),
],AQUA)
S['stage3b_sums']=('Stage 3+ · Three adders: register, tree, accumulator',[
 ('PE psum register','remembers the running sum: 1 → 5 → 8'),
 ('Adder tree: inputs','8 column PEs give 1 2 3 4 5 6 7 8'),
 ('Tree level 1','1+2=3   3+4=7   5+6=11   7+8=15'),
 ('Tree level 2','3+7=10   11+15=26'),
 ('Tree level 3','10+26=36   → 3 levels (a chain needs 7)'),
 ('Accumulator (20-bit)','adds round after round: conv4 = 144 rounds per output'),
],AQUA)
S['stage4_engine']=('Stage 4 · PE array + conv engine: a whole layer',[
 ('Config','conv3: C = 256, M = 384, R = 3, E = 13'),
 ('Load filter rows','same row to all 8 PEs of an array row: [1 2 1] [0 1 0] [1 0 1]'),
 ('Load image rows','own 64-word buffer: column 1 gets rows 1–3, column 2 rows 2–4'),
 ('One start pulse','all 64 PEs run together (lockstep)'),
 ('Tree + 20-bit acc','round 1 starts from the bias; column 1 → [12 14 20]'),
 ('Next channels','conv3: 768 row jobs ÷ 8 = 96 rounds'),
 ('ReLU, shift, clip','ReLU → >> out_shift → clip:  251,300 → 31,412'),
 ('Max pool 3×3 s2','[1 5 2 / 7 3 0 / 4 6 8] → 8 ;  55×55 → 27×27'),
 ('Testbench','5 images × 5 layers = 25/25 bit-exact'),
],VIO)
S['stage5_link']=('Stage 5 · Link: Ethernet brings data, UART brings commands',[
 ('Pack a packet','header E9 · 00 (image) · seq 0000 · addr 000000, then words'),
 ('Words → bytes','pixels [1 2 3] → 01 00 02 00 03 00'),
 ('Ethernet UDP 5005','≤ 1,472 B, ~12 MB/s, one way; buf 01 weights, 02 bias'),
 ('CRC check','write "in pencil" to a FIFO; "ink" it only if the CRC is good'),
 ('UART P','P → E918  (hello, board is alive)'),
 ('UART C','C idx val → K  (set a config register)'),
 ('UART R','R → K or B  (run the layer)'),
 ('UART S','status: busy/done, packets, CRC errors, checksum, cycles'),
 ('UART M','M buf 3 → outputs (ReLU + shift on read); PC compares golden'),
 ('BOARD PASS','9 pkts, 0 CRC err, 5,991 cyc = 0.12 ms, 392 exact'),
],BLUE)
S['stage6_ddr2']=('Stage 6 · DDR2: the big fridge for weights',[
 ('Problem','buffer 4,096 words vs weights 2.47 M words (4.9 MB)'),
 ('Use the DDR2','128 MB on the board: everything fits'),
 ('Send once','PC → Ethernet (buffer id 3) → 1,024-word FIFO'),
 ('ddr_mover.v','FIFO → Lab 7 ddr_if + MIG → DDR2, ~2 s, once'),
 ('tiler.py','calls: 192 + 792 + 176 + 352 + 240 = 1,752'),
 ('UART D 1 src n','copy this call\'s weights: DDR2 → weight buffer'),
 ('Ifmap + bias','still come over Ethernet'),
 ('R (continue flag)','chunks add in the accumulator; chunk 1 has bias'),
 ('Read, next call','ReLU + shift on read, then the next call'),
 ('Result','5 layers bit-exact: 29,063,256 cyc = 581 ms'),
 ('Next step','1 word ≈ 0.4 µs → use 8-word bursts'),
],ORANGE)
S['stage7_verify']=('Stage 7 · Verify bottom-up, then measure',[
 ('Python self-tests','test_pipeline, test_hw_order, verify_refs: pass'),
 ('One PE','pe_p24_check: ALL PASS'),
 ('Layer sim','25/25 bit-exact; conv3 xsim 0/64,896 wrong'),
 ('Link sim','LINK PASS; a bad packet is rejected'),
 ('Board stride-4','392 exact, 0 CRC errors, 0.12 ms'),
 ('Board AlexNet','with DDR2: 5 layers bit-exact, 581 ms per image'),
 ('Timing + size','WNS +0.188 ns @50 MHz; LUT 49,218 (78%)'),
 ('Power + energy','1.43 W (~0.88 W DDR2) × 0.581 s ≈ 0.83 J'),
 ('Accuracy','float 59/86 %  vs  int 57/85 %;  SQNR 50.9 → 17.0 dB'),
 ('vs Eyeriss','~100× gap: mostly platform, not dataflow'),
],AQUA)
for k,(t,st,c) in S.items(): stage(k,t,st,c)
print('ok')
