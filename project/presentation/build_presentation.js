const pptxgen=require('pptxgenjs');
const {applyTheme}=require('/root/.claude/skills/synced/1198b566-05e3-47c7-a01b-e4a2c0d4379b_b9e21c91-b957-4df4-89c6-9c74b9edbeee/pptx/scripts/apply_theme.js');
const P='/home/user/elct918/project/presentation/', R='/home/user/elct918/project/report/figures/';
const THEME={name:'Eyeriss Deep Sea',headFontFace:'Cambria',bodyFontFace:'Calibri',colors:{dk1:'191919',lt1:'FFFFFF',dk2:'0A2540',lt2:'EEF4FD',accent1:'257DE0',accent2:'F47230',accent3:'00B894',accent4:'6A4CE2',accent5:'8FD3FF',accent6:'F2A600',hlink:'257DE0',folHlink:'6A4CE2'}};
const pres=new pptxgen(); pres.layout='LAYOUT_WIDE'; pres.theme={headFontFace:'Cambria',bodyFontFace:'Calibri'};
pres.title='How our Eyeriss accelerator works, stage by stage'; pres.author='Team 1';
const C=pres.SchemeColor;
pres.defineSlideMaster({title:'DARK',background:{color:'0A2540'},slideNumber:{x:12.4,y:7.0,w:0.6,h:0.3,color:'8FD3FF',fontSize:10}});
pres.defineSlideMaster({title:'STAGE',background:{color:'FFFFFF'},
 objects:[{placeholder:{options:{name:'title',type:'title',x:0.6,y:0.3,w:12.1,h:0.8,fontSize:32,bold:true,color:C.text2,align:'left',valign:'middle'},text:''}},
          {text:{text:'ELCT918 · Eyeriss on the Nexys 4 DDR · Team 1',options:{x:0.6,y:7.0,w:8,h:0.3,fontSize:10,color:'888888'}}}],
 slideNumber:{x:12.4,y:7.0,w:0.6,h:0.3,color:'888888',fontSize:10}});
const names=['Quantize','Mapping plan','One PE','PE array + engine','Ethernet + UART link','DDR2 memory','Verify + measure'];
const cols=['257DE0','F47230','00B894','6A4CE2','257DE0','F47230','00B894'];
let s;
pres.addSection({title:'Start'});
s=pres.addSlide({masterName:'DARK',sectionTitle:'Start'});
s.addText('How our Eyeriss accelerator works',{isTextBox:true,x:0.7,y:1.5,w:7.4,h:1.6,fontSize:40,bold:true,color:'FFFFFF',fontFace:'Cambria',valign:'bottom'});
s.addText('From a photo to bit-exact results on the Nexys 4 DDR, in 7 stages',{isTextBox:true,x:0.7,y:3.2,w:7.2,h:0.9,fontSize:20,color:'8FD3FF'});
s.addText('Team 1: Mohamed Amr, Amr Walid Elkamash · ELCT918 · Dr. Eman Azab',{isTextBox:true,x:0.7,y:4.6,w:7.2,h:0.8,fontSize:15,color:'FFFFFF'});
s.addImage({path:R+'board_photo_ddr_run.jpg',x:8.2,y:1.5,w:4.5,h:3.375});
s.addNotes('We will follow one photo through our chip, one stage at a time. Each slide answers three questions: what goes in, what comes out, and what the stage does.');
// overview
s=pres.addSlide({masterName:'STAGE',sectionTitle:'Start'}); s.addText('The big picture: 7 stages',{placeholder:'title'});
names.forEach((n,i)=>{const x=0.6+i*1.75;
 s.addShape(pres.shapes.OVAL,{x:x+0.45,y:1.6,w:0.8,h:0.8,fill:{color:cols[i]},line:{color:cols[i]},objectName:'stage'+(i+1)});
 s.addText(String(i+1),{isTextBox:true,x:x+0.45,y:1.6,w:0.8,h:0.8,fontSize:22,bold:true,color:'FFFFFF',align:'center',valign:'middle',margin:0});
 s.addText(n,{isTextBox:true,x:x,y:2.5,w:1.7,h:0.8,fontSize:14,bold:true,color:'0A2540',align:'center',valign:'top'});
 if(i<6) s.addShape(pres.shapes.LINE,{x:x+1.35,y:2.0,w:1.05,h:0,line:{color:'9AA5B1',width:2,endArrowType:'triangle'}});});
s.addText([{text:'Restaurant analogy',options:{bold:true,breakLine:true,color:'0A2540'}},{text:'1 cut the ingredients small · 2 plan the orders · 3 one cook · 4 a kitchen of 64 cooks · 5 the waiter · 6 the big fridge · 7 the taste test'}],{isTextBox:true,x:0.6,y:3.8,w:12.1,h:1.2,fontSize:18,color:'191919',fill:{color:'EEF4FD'},margin:12});
s.addText('PC side: stages 1, 2 and 7 · FPGA side: stages 3 to 6',{isTextBox:true,x:0.6,y:5.3,w:12,h:0.5,fontSize:15,color:'666666',italic:true});
s.addNotes('Stages 1 and 2 run in Python on the PC before any hardware exists. Stages 3 to 6 are the hardware on the board. Stage 7 checks the board against the PC.');
const st=[
 ['stage1_quantize','Takes','float weights and a photo','Outputs','16-bit integer weights and pixels, plus the golden answers','Does','shrinks the numbers so hardware can use them, and records the right answers','Hardware cannot use 0.37, so we multiply by 2 to the power 14 and round. The PC also computes the correct answer for every output. That answer is the golden reference. Notice step 7: the sum grows past 16 bits, so we use a 20-bit accumulator.'],
 ['stage2_mapping','Takes','layer shapes and the 8 × 8 array','Outputs','which PE gets which filter row and image row, tiles, and a time estimate','Does','plans the work before building hardware (169.5 ms, 60 % of PEs busy)','Each PE gets one filter row and one image row. Each column adds its PEs to make one output row. Walk through column 1: 8 12 16 plus 2 2 2 plus 2 0 2 gives 12 14 20. All columns work at the same time.'],
 ['stage3_one_pe','Takes','one filter row and one image row','Outputs','one row of partial sums','Does','multiply and add while the filter row stays inside the PE','Think of a cashier who keeps the price list on the desk: the list never moves, only the items pass by. The filter row 1 2 1 is loaded once and stays. The image row 1 2 3 4 5 enters one value per cycle. Cycles 1 to 3 give 1, then 5, then 8, so the first output is 8. The next windows give 12 and 16, so this PE outputs 8 12 16. A 16-bit partial sum is enough because one PE only adds 3 to 11 products; the big sums happen later in the 20-bit column accumulator.'],
 ['stage3b_sums','Takes','numbers to add, at three places','Outputs','one row result, one column result, one layer result','Does','the PE register keeps a running sum, the tree adds 8 PEs fast, the accumulator adds rounds','Three adders, three jobs. Inside each PE the psum register remembers the running sum, 1 then 5 then 8, like a cashier keeping a running total. Below each column the adder tree adds the 8 PE results in pairs: 1 to 8 become 3, 7, 11, 15, then 10 and 26, then 36. That takes 3 levels instead of a chain of 7 adds, so the clock can stay fast. Finally the 20-bit accumulator adds round after round, because one output needs many rounds: in conv4 each output needs 144 rounds.','Stage 3+ · Register, tree, accumulator',2],
 ['stage4_engine','Takes','one layer config, filter rows and image rows','Outputs','the layer output, after ReLU and max pooling','Does','runs all 64 PEs from one start pulse, adds each column, then cleans up the result','Think of an exam: one bell starts every student at the same moment, so all 64 PEs run in lockstep. Take conv3: 256 channels, 384 filters, 3 by 3, 13 by 13 output. Each array row gets one filter row, for example 1 2 1, 0 1 0 and 1 0 1, and the same row goes to all 8 PEs in that row. Each PE gets its own image rows in a 64-word buffer: column 1 gets rows 1 to 3, column 2 gets rows 2 to 4. After one start pulse, each column adder tree sums its 8 PEs into a 20-bit accumulator that starts from the bias; column 1 gives 12 14 20. Like adding the marks of each class, we repeat for the next channels: 768 row jobs divided by 8 rows is 96 rounds. Then ReLU, shift by out_shift and clip to 16 bits: 251,300 becomes 31,412. Max pooling 3 by 3 stride 2 keeps the top student in each group of 9: 1 5 2, 7 3 0, 4 6 8 gives 8, and 55 by 55 becomes 27 by 27. The testbench gave 25 out of 25 bit-exact. Why 8 by 8 and not 12 by 14 like Eyeriss? 64 PEs plus DDR2 already use 78 percent of the LUTs, so 168 PEs would not fit; timing slack is only +0.188 ns; and 8 rows give a clean 3-level adder tree.'],
 ['stage5_link','Takes','data from the PC over Ethernet, commands over UART','Outputs','results back to the PC over UART','Does','moves big data on one road and short commands on another','Think of a delivery truck and a phone. The truck is Ethernet: it brings the groceries, meaning the image, weights and biases. Every packet starts with an 8-byte header: E9, then the buffer (00 image, 01 weights, 02 biases), then a sequence number and an address. The words follow as bytes, so pixels 1 2 3 become 01 00 02 00 03 00. Packets go over UDP port 5005, at most 1,472 bytes each, about 12 MB per second, one way. At the door the box is checked: Lab 6 RMII and udp_rx check the CRC, and our eth_loader writes each packet into a FIFO in pencil and only inks it if the CRC is good. The phone is UART, for short instructions to the chef. P answers E918 to say hello. C index value sets a config register and answers K. R runs the layer and answers K or B. S returns the status: busy or done, packets, CRC errors, checksum and cycles. M buffer 3 reads the outputs with ReLU and shift applied on the way out, and the PC compares them with the golden answers. On the board: 9 packets, 0 CRC errors, 5,991 cycles, which is 0.12 ms at 50 MHz, and all 392 outputs were bit-exact.'],
 ['stage6_ddr2','Takes','all AlexNet weights, once','Outputs','the weights each call needs, when it needs them','Does','stores what does not fit on the chip and fetches one call at a time','Think of a kitchen. The fridge is the DDR2: 128 MB holds everything. The cook\'s counter is the on-chip weight buffer: only 4,096 words, one dish at a time, while AlexNet has 2.47 million weight words, 4.9 MB. So the PC sends all weights once over Ethernet with buffer id 3 into a 1,024-word FIFO, and ddr_mover.v writes them into the DDR2 through the unchanged Lab 7 ddr_if and MIG, one word at a time. That takes about 2 seconds and is done once. tiler.py cuts each layer into calls: 192, 792, 176, 352 and 240, which is 1,752 calls per image. For each call a helper fetches that dish: UART D 1 src n copies the call\'s weights from DDR2 to the weight buffer, while the ifmap tile and the bias still come over Ethernet. R runs the call; the continue flag adds each channel chunk into the 20-bit accumulator, and the first chunk carries the bias. We read the output with ReLU and shift on read, then move to the next call. Result: all 5 layers bit-exact on the board, 29,063,256 cycles, 581 ms per image at 50 MHz. The bottleneck is single-word DDR2 access, about 0.4 microseconds per word. Carrying a full tray, meaning 8-word bursts, is the next speed-up.'],
 ['stage7_verify','Takes','the chip outputs and the golden answers','Outputs','PASS or FAIL, plus time, power, energy and accuracy','Does','proves the chip is right and measures what it costs','We compare every single output with the golden answer from stage 1. All 2,424,960 outputs matched. Then we measure: 581 milliseconds per image, 1.43 watts, so about 0.83 joules per image.'],
];
pres.addSection({title:'Stages'});
let sn=0; st.forEach((d)=>{s=pres.addSlide({masterName:'STAGE',sectionTitle:'Stages'});
 let i; if(d[8]){i=d[9];} else {i=sn; sn++;}
 s.addText(d[8]||('Stage '+(i+1)+' · '+names[i]),{placeholder:'title'});
 [[d[1],d[2]],[d[3],d[4]],[d[5],d[6]]].forEach((p,j)=>{const y=1.35+j*1.85;
  s.addShape(pres.shapes.ROUNDED_RECTANGLE,{x:0.6,y:y,w:3.7,h:1.65,fill:{color:'EEF4FD'},line:{color:'EEF4FD'},rectRadius:0.1,objectName:'card'});
  s.addText([{text:p[0],options:{bold:true,fontSize:16,color:cols[i],breakLine:true}},{text:p[1],options:{fontSize:15,color:'191919'}}],{isTextBox:true,x:0.8,y:y+0.1,w:3.3,h:1.45,valign:'top',margin:0,paraSpaceAfter:4});});
 const im=require('fs').readFileSync(P+d[0]+'_final.png'); const W=im.readUInt32BE(16),H=im.readUInt32BE(20);
 let w=8.2,h=w*H/W; if(h>5.4){h=5.4;w=h*W/H;}
 s.addImage({path:P+d[0]+'.gif',x:4.55+(8.2-w)/2,y:1.35,w:w,h:h});
 s.addNotes(d[7]);});
// whole flow
pres.addSection({title:'End'});
s=pres.addSlide({masterName:'STAGE',sectionTitle:'End'}); s.addText('All stages together: one image through the board',{placeholder:'title'});
s.addImage({path:P+'gif3_system_flow.gif',x:2.0,y:1.2,w:9.3,h:9.3*0.58});
s.addNotes('Weights go to DDR2 once. Then for each call: the image tile comes by Ethernet, D copies the weights, C and R run the array, and M reads the results by UART. This repeats 1,752 times per image.');
s=pres.addSlide({masterName:'DARK',sectionTitle:'End'});
s.addText('What we showed',{isTextBox:true,x:0.7,y:0.7,w:11.9,h:1.0,fontSize:36,bold:true,color:'FFFFFF',fontFace:'Cambria'});
const big=[['0 wrong','of 2,424,960 outputs'],['581 ms','per image at 50 MHz'],['0.83 J','per image (1.43 W)'],['57 / 85 %','top-1 / top-5']];
big.forEach((b,i)=>{const x=0.7+i*3.05;
 s.addText([{text:b[0],options:{fontSize:34,bold:true,color:'8FD3FF',fontFace:'Cambria',breakLine:true}},{text:b[1],options:{fontSize:15,color:'FFFFFF'}}],{isTextBox:true,x:x,y:2.3,w:2.85,h:1.6,valign:'top',margin:0});});
s.addText('Thank you · Questions',{isTextBox:true,x:0.7,y:5.6,w:8,h:0.6,fontSize:22,color:'8FD3FF',fontFace:'Cambria'});
s.addNotes('Every output matched the PC. The chip is slower and uses more energy than the real Eyeriss chip, mostly because it is an FPGA and the DDR2 memory costs a lot of power. That itself supports the paper: moving data is the expensive part.');
(async()=>{const f=P+'ELCT918_Eyeriss_presentation.pptx';await pres.writeFile({fileName:f});await applyTheme(f,THEME);console.log('done');})();
