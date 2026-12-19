import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt, numpy as np
OUT='/tmp/work/out/'
BLUE='#257de0'; ORANGE='#f47230'; AQUA='#00b894'; INK='#191919'; INK2='#666666'; GRID='#e6e6e6'
plt.rcParams.update({'font.family':'DejaVu Sans','font.size':11,'axes.edgecolor':'#bbbbbb','axes.labelcolor':INK2,'xtick.color':INK2,'ytick.color':INK2})
L=['conv1','conv2','conv3','conv4','conv5']
plan=[1735836,5128960,3108096,4188672,2792448]
sim=[2149673,5552129,3328513,4633601,3106817]
board=[3148992,11728728,4262768,5943008,3979760]
ms=lambda a:[v/50e6*1e3 for v in a]
fig,ax=plt.subplots(figsize=(10,5))
x=np.arange(5); w=0.26
for k,(d,c,n) in enumerate([(plan,BLUE,'Task 2 plan (PE compute)'),(sim,ORANGE,'RTL simulation, untiled'),(board,AQUA,'Board, tiled, DDR2 build')]):
    b=ax.bar(x+(k-1)*(w+0.02),ms(d),w,color=c,label=n,zorder=3)
for i,v in enumerate(ms(board)): ax.text(x[i]+w+0.02,v+3,f'{v:.0f}',ha='center',fontsize=9,color=INK)
ax.set_xticks(x,L); ax.set_ylabel('ms per image at 50 MHz')
ax.grid(axis='y',color=GRID,zorder=0); ax.spines[['top','right']].set_visible(False)
ax.legend(frameon=False,loc='upper right')
ax.set_title('Latency per layer: plan vs simulation vs board (total 339 / 375 / 581 ms)',loc='left',fontsize=12,color=INK,weight='bold')
fig.tight_layout(); fig.savefig(OUT+'chart_latency_per_layer.png',dpi=150); plt.close(fig)

items=[('I/O (DDR2 pins)',0.554,1),('MMCMs (ours + MIG)',0.215,0),('Signals',0.134,0),('Device static',0.111,0),('PLL (MIG)',0.111,1),('PHASERs (MIG)',0.106,1),('Slice logic',0.075,0),('Clocks',0.057,0),('DSP',0.035,0),('BRAM',0.034,0)]
fig,ax=plt.subplots(figsize=(10,4.8))
y=np.arange(len(items))[::-1]
for yi,(n,v,d) in zip(y,items):
    ax.barh(yi,v,0.7,color=ORANGE if d else BLUE,zorder=3)
    ax.text(v+0.008,yi,f'{v:.3f} W',va='center',fontsize=9.5,color=INK)
ax.set_yticks(y,[i[0] for i in items]); ax.set_xlabel('W (Vivado, vectorless, final build)')
ax.grid(axis='x',color=GRID,zorder=0); ax.spines[['top','right']].set_visible(False); ax.set_xlim(0,0.65)
from matplotlib.patches import Patch
ax.legend(handles=[Patch(color=ORANGE,label='DDR2 memory interface'),Patch(color=BLUE,label='Everything else')],frameon=False,loc='lower right')
ax.set_title('Where the 1.432 W goes: the DDR2 interface dominates, the PE array is small',loc='left',fontsize=12,color=INK,weight='bold')
fig.tight_layout(); fig.savefig(OUT+'chart_power_breakdown.png',dpi=150); plt.close(fig)
print('ok')
