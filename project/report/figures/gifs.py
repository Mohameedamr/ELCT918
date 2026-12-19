import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch, Rectangle, FancyArrowPatch
from PIL import Image
import io, numpy as np
OUT='/tmp/work/out/'
BLUE='#257de0'; ORANGE='#f47230'; AQUA='#00b894'; YEL='#f2a600'; VIO='#6a4ce2'
INK='#191919'; INK2='#666666'; GRID='#d9d9d9'; LIGHT='#f3f6fa'
plt.rcParams.update({'font.family':'DejaVu Sans','font.size':11})

def fig2img(fig):
    b=io.BytesIO(); fig.savefig(b,format='png',dpi=100,facecolor='white'); plt.close(fig); b.seek(0)
    return Image.open(b).convert('RGB')

def save(frames, name, durs):
    pal=[f.convert('P',palette=Image.ADAPTIVE,colors=128) for f in frames]
    pal[0].save(OUT+name+'.gif',save_all=True,append_images=pal[1:],duration=durs,loop=0,optimize=True)
    frames[-1].save(OUT+name+'_still.png')

def box(ax,x,y,w,h,txt,fc='white',ec=INK2,lw=1.2,fs=10,tc=INK,bold=False,sub=None):
    ax.add_patch(FancyBboxPatch((x,y),w,h,boxstyle='round,pad=0.02,rounding_size=0.08',fc=fc,ec=ec,lw=lw))
    if sub:
        ax.text(x+w/2,y+h*0.62,txt,ha='center',va='center',fontsize=fs,color=tc,weight='bold' if bold else 'normal')
        ax.text(x+w/2,y+h*0.28,sub,ha='center',va='center',fontsize=fs-2,color=INK2)
    else:
        ax.text(x+w/2,y+h/2,txt,ha='center',va='center',fontsize=fs,color=tc,weight='bold' if bold else 'normal')

def canvas(w=10,h=5.6):
    fig=plt.figure(figsize=(w,h)); ax=fig.add_axes([0,0,1,1]); ax.set_xlim(0,w); ax.set_ylim(0,h); ax.axis('off'); return fig,ax

# ---------------- GIF 1: one PE does a 1-D convolution ----------------
def gif_pe():
    w=[1,2,1]; x=[3,1,4,1,5,9,2]; E=len(x)-len(w)+1
    frames=[];durs=[]
    for step in range(E+1):
        fig,ax=canvas(10,4.6)
        ax.text(0.3,4.25,'Inside one PE: a 1-D convolution (one filter row slides along one ifmap row)',fontsize=13,weight='bold',color=INK)
        ax.text(0.3,0.25,'The filter row stays in the PE ("row stationary"); the ifmap values stream in; one partial sum comes out per position.',fontsize=9.5,color=INK2)
        ax.text(0.3,3.45,'ifmap row',fontsize=10,color=INK2)
        for i,v in enumerate(x):
            on = step<E and step<=i<step+3
            box(ax,2.0+i*0.9,3.2,0.8,0.6,str(v),fc='#dceafb' if on else 'white',ec=BLUE if on else INK2,lw=2 if on else 1.2,fs=13)
        ax.text(0.3,2.45,'filter row\n(kept in PE)',fontsize=10,color=INK2)
        if step<E:
            for k,v in enumerate(w):
                box(ax,2.0+(step+k)*0.9,2.2,0.8,0.6,str(v),fc='#fde3d4',ec=ORANGE,lw=2,fs=13)
        ax.text(0.3,1.35,'partial sums\n(psum out)',fontsize=10,color=INK2)
        for e in range(E):
            done = e<step or step==E
            cur = e==step and step<E
            s=sum(w[k]*x[e+k] for k in range(3))
            box(ax,2.0+(e+1)*0.9,1.1,0.8,0.6,str(s) if (done or cur) else '',fc='#d6f5ee' if (done or cur) else 'white',ec=AQUA if cur else INK2,lw=2 if cur else 1.2,fs=13)
        if step<E:
            terms=' + '.join(f'{w[k]}x{x[step+k]}' for k in range(3))
            ax.text(8.6,2.5,f'{terms}\n= {sum(w[k]*x[step+k] for k in range(3))}',fontsize=12,ha='center',color=INK,
                    bbox=dict(boxstyle='round',fc=LIGHT,ec=GRID))
        else:
            ax.text(8.6,2.5,'done: 5 outputs\nfrom 3 taps x 5 positions\n= 15 multiply-adds',fontsize=11,ha='center',color=INK,bbox=dict(boxstyle='round',fc=LIGHT,ec=GRID))
        frames.append(fig2img(fig)); durs.append(1300 if step<E else 2600)
    save(frames,'gif1_pe_1d_conv',durs)

# ---------------- GIF 2: row-stationary on the array ----------------
def gif_rs():
    R=3; Eo=3
    stages=[
     ('1. Filter rows are broadcast along array rows (each PE row keeps one filter row: weight reuse)', 'f'),
     ('2. Ifmap rows go in diagonally: the same ifmap row is reused by several PEs (input reuse)', 'i'),
     ('3. Every PE runs its 1-D convolution at the same time (all in lockstep)', 'r'),
     ('4. Each column adds its PEs\' partial sums: column j makes output row j (psum reuse)', 's'),
     ('Our version: 8 x 8 = 64 PEs; a column adder tree (8 x 16 b -> 19 b) + 20-bit accumulator per column', 'o'),
    ]
    frames=[];durs=[]
    fc_f=['#fde3d4','#fcd0b5','#f9b48d']; fc_i=['#e3effc','#c9dff8','#aacdf4','#8bbaf0','#6ca7eb']
    for si,(cap,mode) in enumerate(stages):
        for sub in range(3):
            fig,ax=canvas(10,6)
            ax.text(0.3,5.6,'Row-stationary dataflow (Eyeriss) on a 3 x 3 example: filter 3 rows, ifmap 5 rows, output 3 rows',fontsize=12,weight='bold')
            ax.text(0.3,5.15,cap,fontsize=10.5,color=BLUE if mode!='o' else VIO)
            x0,y0,cw,ch=2.6,0.45,1.55,0.95
            for i in range(R):
                ax.text(x0-0.15,y0+(R-1-i)*1.15+0.47,f'filter row {i+1}',ha='right',va='center',fontsize=10,color=ORANGE if si>=0 else INK2)
            for j in range(Eo):
                for i in range(R):
                    px=x0+j*(cw+0.35); py=y0+(R-1-i)*1.15
                    show_f = si>=0 and (si>0 or sub>=0)
                    show_i = si>=1
                    lines=[]
                    if show_f: lines.append(f'W{i+1}')
                    if show_i: lines.append(f'I{i+j+1}')
                    run = si==2 and sub%2==0
                    fc='white'
                    if si==0: fc=fc_f[i]
                    elif si==1: fc=fc_i[i+j]
                    elif si>=2: fc='#d6f5ee' if run or si>=3 else 'white'
                    ax.add_patch(FancyBboxPatch((px,py),cw,ch,boxstyle='round,pad=0.02,rounding_size=0.08',fc=fc,ec=INK2,lw=1.2))
                    ax.text(px+cw/2,py+ch*0.68,f'PE {i+1},{j+1}',ha='center',fontsize=8.5,color=INK2)
                    ax.text(px+cw/2,py+ch*0.3,'  '.join(lines),ha='center',fontsize=11,weight='bold',color=INK)
                    if si==2 and run:
                        ax.text(px+cw-0.05,py+ch-0.05,'*',ha='right',va='top',fontsize=14,color=AQUA)
            if si>=3:
                for j in range(Eo):
                    px=x0+j*(cw+0.35)
                    ytop=y0+(R-1)*1.15+ch
                    ax.annotate('',xy=(px+cw+0.13,ytop+0.3),xytext=(px+cw+0.13,y0),arrowprops=dict(arrowstyle='-|>',color=AQUA,lw=2.5,alpha=0.4+0.3*sub))
                    if sub>0:
                        lab='O%d'%(j+1) if mode=='s' else 'sum -> 20 b acc'
                        box(ax,px,ytop+0.3,cw,0.5,lab,fc='#d6f5ee',ec=AQUA,fs=10,bold=True)
            if si==1:
                ax.text(8.15,2.2,'same colour =\nsame ifmap row\n(I2, I3, I4 each\nused by 2-3 PEs)',fontsize=9.5,color=INK2)
            if si==0:
                ax.text(8.15,2.2,'each row of PEs\nholds one filter\nrow for the whole\npass',fontsize=9.5,color=INK2)
            if mode=='o':
                ax.text(8.15,1.4,'Eyeriss: psums pass\nPE to PE upward.\nOurs: Lab 5 PE has no\npsum input, so a\ncolumn adder tree\nsums all 8 rows at\nonce. Each array\nrow = one (channel,\nfilter row[, phase]).',fontsize=8.8,color=INK)
            frames.append(fig2img(fig)); durs.append(900)
        durs[-1]=2200
    save(frames,'gif2_row_stationary',durs)

# ---------------- GIF 3: system flow ----------------
def gif_sys():
    B={  # name: x,y,w,h,label,sub
     'pc':(0.2,2.0,1.6,2.6,'PC host','Python\ntiler.py\nboard_run.py'),
     'eth':(2.4,4.3,1.7,0.9,'Ethernet RX','Lab 6, RMII/UDP'),
     'ldr':(4.6,4.3,1.7,0.9,'eth_loader','CRC-safe FIFO'),
     'ddr':(8.1,4.3,1.7,0.9,'DDR2 (128 MB)','weights, MIG'),
     'buf':(4.6,2.8,1.7,0.9,'ifmap + weight','buffers 4K x 8'),
     'arr':(6.7,2.6,1.7,1.3,'8 x 8 PE array','64 Lab 5 PEs'),
     'out':(8.6,2.8,1.3,0.9,'output buf','20 b sums'),
     'cmd':(4.6,1.1,1.7,0.9,'cmd_unit','UART ISA'),
     'uart':(2.4,1.1,1.7,0.9,'UART','921,600 baud'),
    }
    steps=[
     ('Once: all conv weights (2.47 M words, 4.9 MB) go PC -> Ethernet -> DDR2 (4.9 s)',['pc','eth','ldr','ddr'],ORANGE,[('pc','eth'),('eth','ldr'),('ldr','ddr')]),
     ('Per call: PC sends the input tile + bias over Ethernet into the ifmap buffer',['pc','eth','ldr','buf'],BLUE,[('pc','eth'),('eth','ldr'),('ldr','buf')]),
     ('Command D (over UART): copy this call\'s weights DDR2 -> weight buffer',['uart','cmd','ddr','buf'],ORANGE,[('pc','uart'),('uart','cmd'),('ddr','buf')]),
     ('Command C + R: set 16 config registers, then RUN the 64-PE array',['uart','cmd','buf','arr'],VIO,[('pc','uart'),('uart','cmd'),('cmd','arr'),('buf','arr')]),
     ('Array writes 20-bit partial sums into the output buffer (channel chunks add up)',['arr','out'],AQUA,[('arr','out')]),
     ('Command M: ReLU + shift + saturate, read results back to the PC over UART',['out','cmd','uart','pc'],AQUA,[('out','cmd'),('cmd','uart'),('uart','pc')]),
     ('Repeat: 1,752 calls per image, 29.1 M cycles = 581 ms at 50 MHz; every output bit-exact',[],INK,[]),
    ]
    def ctr(k): x,y,w,h,*_=B[k]; return x+w/2,y+h/2
    def edge(a,b):
        ax_,ay,aw,ah,*_=B[a]; bx,by,bw,bh,*_=B[b]
        (x1,y1),(x2,y2)=ctr(a),ctr(b)
        # clip to box border
        def clip(cx,cy,w,h,dx,dy):
            t=min(abs((w/2)/dx) if dx else 1e9, abs((h/2)/dy) if dy else 1e9)
            return cx+dx*t, cy+dy*t
        dx,dy=x2-x1,y2-y1
        p1=clip(x1,y1,aw+0.05,ah+0.05,dx,dy); p2=clip(x2,y2,bw+0.05,bh+0.05,-dx,-dy)
        return p1,p2
    frames=[];durs=[]
    for si,(cap,act,col,edges) in enumerate(steps):
        n=6 if edges else 1
        for t in range(n):
            fig,ax=canvas(10,5.8)
            ax.text(0.2,5.5,'How one image flows through our system (Nexys 4 DDR, xc7a100t, 50 MHz)',fontsize=13,weight='bold')
            ax.add_patch(FancyBboxPatch((2.2,0.8),7.8,4.6,boxstyle='round,pad=0.02,rounding_size=0.1',fc='none',ec=GRID,lw=1.2,ls='--'))
            ax.text(9.9,0.9,'FPGA',ha='right',fontsize=9,color=INK2)
            for k,(x,y,w,h,l,s) in B.items():
                on=k in act
                box(ax,x,y,w,h,l,fc='#eef4fd' if (on and k!='arr') else ('#e3f6ef' if (k=='arr' and on) else 'white'),ec=col if on else GRID,lw=2.2 if on else 1.2,fs=10,bold=on,sub=s)
            # static faint links
            for a,b in [('pc','eth'),('eth','ldr'),('ldr','ddr'),('ldr','buf'),('ddr','buf'),('buf','arr'),('arr','out'),('out','cmd'),('cmd','arr'),('uart','cmd'),('pc','uart')]:
                p1,p2=edge(a,b); ax.plot([p1[0],p2[0]],[p1[1],p2[1]],color=GRID,lw=1,zorder=0)
            for a,b in edges:
                p1,p2=edge(a,b)
                ax.annotate('',xy=p2,xytext=p1,arrowprops=dict(arrowstyle='-|>',color=col,lw=2.2))
                f=(t+0.5)/n
                ax.plot(p1[0]+(p2[0]-p1[0])*f,p1[1]+(p2[1]-p1[1])*f,'o',ms=10,color=col,mec='white',mew=1.5,zorder=5)
            ax.text(0.2,0.3,f'Step {si+1}/7: {cap}',fontsize=10.5,color=INK,bbox=dict(boxstyle='round',fc=LIGHT,ec=GRID))
            frames.append(fig2img(fig)); durs.append(350)
        durs[-1]=1800
    durs[-1]=3500
    save(frames,'gif3_system_flow',durs)

# ---------------- GIF 4: polyphase stride 4 ----------------
def gif_poly():
    cols=[BLUE,ORANGE,AQUA,VIO]; fcs=['#dceafb','#fde3d4','#d6f5ee','#e6e0fb']
    frames=[];durs=[]
    for st in range(6):
        fig,ax=canvas(10,5.0)
        ax.text(0.2,4.45,'conv1 has stride 4, but the Lab 5 PE only does stride 1: polyphase split',fontsize=13,weight='bold')
        ax.text(0.2,4.0,'An 11-tap filter row, taps 0..10. Tap s is in phase s mod 4. Output column j reads ifmap column 4j + s.',fontsize=10,color=INK2)
        ax.text(0.2,3.25,'filter taps',fontsize=10,color=INK2)
        for s in range(12):
            ph=s%4; show = st>=1 and (st-1>=ph or st==5)
            lab=str(s) if s<11 else '0*'
            box(ax,1.4+s*0.62,3.0,0.55,0.5,lab,fc=fcs[ph] if show else 'white',ec=cols[ph] if show else INK2,fs=10)
        ax.text(1.4+11*0.62+0.28,2.75,'*padding tap = 0',fontsize=8,color=INK2,ha='center')
        for ph in range(4):
            if st>=ph+1:
                taps=[s for s in range(12) if s%4==ph]
                y=2.2-ph*0.5
                ax.text(0.2,y+0.12,f'phase {ph}',fontsize=10,color=cols[ph],weight='bold')
                for k,s in enumerate(taps):
                    box(ax,1.4+k*0.62,y,0.55,0.4,str(s) if s<11 else '0',fc=fcs[ph],ec=cols[ph],fs=9.5)
                ax.text(3.4,y+0.12,f'3 taps, stride 1 over ifmap columns {ph}, {ph+4}, {ph+8}, ...  -> one row unit on one PE row',fontsize=9.5,color=INK)
        if st==5:
            ax.text(0.2,0.12,'The 4 stride-1 jobs add into the same output, so the result is exactly the stride-4 convolution.\nconv1 direct sweep (S = 11): 5.93 M cycles at 18.5 % PE use.  Polyphase: 1.74 M cycles at 63.3 % use.',fontsize=9,color=INK,bbox=dict(boxstyle='round',fc=LIGHT,ec=GRID))
        frames.append(fig2img(fig)); durs.append(1100)
    durs[-1]=3500
    save(frames,'gif4_polyphase_stride4',durs)

gif_pe(); gif_rs(); gif_sys(); gif_poly()
print('ok')
