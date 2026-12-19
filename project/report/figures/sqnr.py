import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt, numpy as np
BLUE='#257de0'; ORANGE='#f47230'; INK='#191919'; INK2='#666666'
plt.rcParams.update({'font.family':'DejaVu Sans','font.size':11,'axes.edgecolor':'#bbbbbb','xtick.color':INK2,'ytick.color':INK2,'axes.labelcolor':INK2})
L=['conv1','conv2','conv3','conv4','conv5']; b=[35.1,11.4,12.5,9.6,9.2]; a=[50.9,21.9,19.8,17.6,17.0]
fig,ax=plt.subplots(figsize=(10,4.3)); x=np.arange(5); w=0.36
ax.bar(x-w/2-0.01,b,w,color=ORANGE,label='before bias correction',zorder=3); ax.bar(x+w/2+0.01,a,w,color=BLUE,label='after bias correction (final)',zorder=3)
for i,v in enumerate(a): ax.text(x[i]+w/2,v+0.8,f'{v}',ha='center',fontsize=9.5,color=INK)
ax.set_xticks(x,L); ax.set_ylabel('SQNR (dB), 100 images'); ax.grid(axis='y',color='#e6e6e6',zorder=0); ax.spines[['top','right']].set_visible(False); ax.legend(frameon=False)
ax.set_title('Per-layer SQNR: the bias correction gains 7 to 16 dB',loc='left',fontsize=12,weight='bold',color=INK)
fig.tight_layout(); fig.savefig('/home/user/elct918/project/report/figures/chart_sqnr.png',dpi=150)
