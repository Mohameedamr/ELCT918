const pptxgen = require('pptxgenjs');
const { applyTheme } = require('/root/.claude/skills/synced/1198b566-05e3-47c7-a01b-e4a2c0d4379b_b9e21c91-b957-4df4-89c6-9c74b9edbeee/pptx/scripts/apply_theme.js');
const R='/home/user/elct918/project/report/figures/', G='/home/user/elct918/project/presentation/';
const THEME={name:'Eyeriss Deep Sea',headFontFace:'Cambria',bodyFontFace:'Calibri',colors:{dk1:'191919',lt1:'FFFFFF',dk2:'0A2540',lt2:'EEF4FD',accent1:'257DE0',accent2:'F47230',accent3:'00B894',accent4:'6A4CE2',accent5:'8FD3FF',accent6:'F2A600',hlink:'257DE0',folHlink:'6A4CE2'}};
const pres=new pptxgen(); pres.layout='LAYOUT_WIDE'; pres.theme={headFontFace:'Cambria',bodyFontFace:'Calibri'};
pres.title='ELCT918 Eyeriss on the Nexys 4 DDR'; pres.author='Team 1';
const C=pres.SchemeColor;
pres.defineSlideMaster({title:'TITLE_DARK',background:{color:'0A2540'},objects:[],
  slideNumber:{x:12.4,y:7.0,w:0.6,h:0.3,color:'8FD3FF',fontSize:10}});
pres.defineSlideMaster({title:'CONTENT',background:{color:'FFFFFF'},
  objects:[{placeholder:{options:{name:'title',type:'title',x:0.6,y:0.35,w:12.1,h:0.8,fontSize:32,bold:true,color:C.text2,valign:'middle'},text:''}},
           {text:{text:'ELCT918 · Eyeriss on the Nexys 4 DDR · Team 1',options:{x:0.6,y:7.0,w:8,h:0.3,fontSize:10,color:'888888'}}}],
  slideNumber:{x:12.4,y:7.0,w:0.6,h:0.3,color:'888888',fontSize:10}});
const T=(s,t)=>s.addText(t,{placeholder:'title'});
const txt=(s,items,o)=>s.addText(items.map((t,i)=>({text:t,options:{bullet:true,breakLine:i<items.length-1}})),Object.assign({isTextBox:true,fontSize:16,color:C.text1,paraSpaceAfter:8,valign:'top'},o));
const cap=(s,t,o)=>s.addText(t,Object.assign({isTextBox:true,fontSize:11,italic:true,color:'666666'},o));
const card=(s,x,y,w,h,big,small,col)=>{s.addShape(pres.shapes.ROUNDED_RECTANGLE,{x,y,w,h,fill:{color:'EEF4FD'},line:{color:'EEF4FD'},rectRadius:0.12,objectName:'card'});
 s.addText(big,{isTextBox:true,x:x+0.2,y:y+0.15,w:w-0.4,h:h*0.55,fontSize:30,bold:true,color:col||C.accent1,fontFace:'Cambria',valign:'bottom',margin:0});
 s.addText(small,{isTextBox:true,x:x+0.2,y:y+h*0.62,w:w-0.4,h:h*0.33,fontSize:13,color:C.text1,valign:'top',margin:0});};
let s;
// 1 title
pres.addSection({title:'Intro'});
s=pres.addSlide({masterName:'TITLE_DARK',sectionTitle:'Intro'});
s.addText('From Processing Element to Accelerator',{isTextBox:true,x:0.7,y:1.4,w:7.2,h:1.6,fontSize:40,bold:true,color:'FFFFFF',fontFace:'Cambria',valign:'bottom'});
s.addText('Validating the Eyeriss row-stationary architecture on the Nexys 4 DDR',{isTextBox:true,x:0.7,y:3.05,w:7.0,h:0.9,fontSize:20,color:'8FD3FF'});
s.addText([{text:'Team 1: Mohamed Amr, Amr Walid Elkamash',options:{breakLine:true}},{text:'ELCT918 · Dr. Eman Azab · MSc Eng. Nour ElShahawy',options:{breakLine:true}},{text:'German University in Cairo · December 2026'}],{isTextBox:true,x:0.7,y:4.6,w:7,h:1.3,fontSize:15,color:'FFFFFF',paraSpaceAfter:4});
s.addImage({path:R+'board_photo_ddr_run.jpg',x:7.9,y:1.4,w:4.8,h:3.6});
s.addNotes('Title. We built an Eyeriss-style accelerator on the Nexys 4 DDR and ran AlexNet conv1-conv5 on it, bit-exact.');
// 2 paper
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Intro'}); T(s,'Eyeriss: moving data costs more than computing');
txt(s,['A DRAM access costs far more energy than a multiply-accumulate','Row-stationary (RS) dataflow keeps data in small PE scratchpads and reuses it','Filter rows reused across a row, ifmap rows on diagonals, psums summed down columns','Chip adds a 108 kB buffer, multicast NoC, zero gating and RLC compression'],{x:0.6,y:1.4,w:6.4,h:4.6});
card(s,7.4,1.4,2.6,1.6,'168','PEs (12 × 14), 65 nm');card(s,10.2,1.4,2.6,1.6,'34.7 fps','AlexNet conv1–5, batch 4');
card(s,7.4,3.3,2.6,1.6,'278 mW','measured chip power');card(s,10.2,3.3,2.6,1.6,'83.1','GMAC/s per W');
cap(s,'Chen, Krishna, Emer, Sze, IEEE JSSC 52(1), 2017',{x:7.4,y:5.1,w:5.4,h:0.4});
s.addNotes('The paper\'s claim: data movement dominates energy, and RS minimizes it.');
// 3 PE gif
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Intro'}); T(s,'Inside one PE: the filter row stays, the image row streams');
s.addImage({path:G+'gif1_pe_1d_conv.gif',x:0.9,y:1.4,w:11.5,h:11.5*460/1000});
s.addNotes('Example: filter [1,2,1] over [3,1,4,1,5,9,2] gives 9,10,11,20,25. The filter is loaded once.');
// 4 RS gif
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Intro'}); T(s,'Row stationary on the array: three kinds of reuse');
s.addImage({path:G+'gif2_row_stationary.gif',x:2.1,y:1.25,w:9.2,h:9.2*0.6});
s.addNotes('Filter rows horizontally, ifmap rows diagonally, psums vertically. Last frame: our column adder tree.');
// 5 results
pres.addSection({title:'Results'});
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Results'}); T(s,'Result: all five AlexNet conv layers bit-exact on the board');
card(s,0.6,1.5,3.85,2.0,'0 of 2,424,960','outputs wrong (5 images × 5 layers)',C.accent3);
card(s,4.75,1.5,3.85,2.0,'581 ms','per image, 29.1 M cycles at 50 MHz');
card(s,8.9,1.5,3.85,2.0,'57 % / 85 %','top-1 / top-5 (float 59 / 86)');
card(s,0.6,3.8,3.85,2.0,'1.43 W','Vivado estimate, ≈ 0.83 J per image',C.accent2);
card(s,4.75,3.8,3.85,2.0,'78 % LUTs','49,218 LUTs, 83 DSP, 37.5 BRAM');
card(s,8.9,3.8,3.85,2.0,'+0.188 ns','slack at 50 MHz, all constraints met');
s.addNotes('Levels A, B, C done; D done except the 4.7-hour 100-image board run.');
// 6 task1
pres.addSection({title:'Tasks'});
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Tasks'}); T(s,'Task 1: 8-bit model, 20-bit accumulators, bias correction');
s.addImage({path:R+'chart_sqnr.png',x:5.6,y:1.4,w:7.2,h:7.2*430/1000});
txt(s,['Float 59 / 86 %, quantized 57 / 85 % (100 images)','20-bit wrapping accumulator: 0 overflows','PE psum wrap found and fixed by raising the shift','Truncation bias (−180 to −571 LSB) corrected: +7 to +16 dB SQNR'],{x:0.6,y:1.4,w:4.8,h:4.8,fontSize:15});
s.addNotes('Bit-accurate Python model in hardware order is the golden reference for every test.');
// 7 block diagram
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Tasks'}); T(s,'Task 2: our architecture');
s.addImage({path:R+'block_diagram.png',x:0.6,y:1.25,w:7.6,h:7.6*954/1344});
txt(s,['8 × 8 = 64 unchanged Lab 5 PEs in lockstep','Column adder tree + 20-bit accumulator replaces the psum chain','Weights in DDR2, data over Ethernet, commands over UART','Plan: 169.5 ms at 100 MHz, 60.4 % utilization'],{x:8.5,y:1.4,w:4.3,h:5,fontSize:15});
s.addNotes('T = M/(P f u) = 655.6M/(64 × 100 MHz × 0.604) = 169.5 ms.');
// 8 polyphase
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Tasks'}); T(s,'Stride 4 without changing the PE: polyphase');
s.addImage({path:G+'gif4_polyphase_stride4.gif',x:1.4,y:1.3,w:10.5,h:10.5*0.5});
s.addNotes('Direct sweep 5.93 M cycles at 18.5 %; polyphase 1.74 M cycles at 63.3 %.');
// 9 system flow
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Tasks'}); T(s,'Task 3: how one image flows through the board');
s.addImage({path:G+'gif3_system_flow.gif',x:1.9,y:1.2,w:9.6,h:9.6*0.58});
s.addNotes('Weights to DDR2 once; then 1,752 calls: ifmap over Ethernet, D, C, R, M over UART.');
// 10 validation ladder
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Tasks'}); T(s,'Task 4: validation from simulation to the board');
const steps=[['Verilator','5 images × 5 layers','25 / 25 bit-exact'],['Vivado xsim','real conv3','0 / 64,896 wrong'],['Link in xsim','Ethernet + UART + engine','LINK PASS'],['Board, DDR2','conv1–5, 5 images','0 / 2,424,960 wrong']];
steps.forEach((t,i)=>{const x=0.6+i*3.1;
 s.addShape(pres.shapes.OVAL,{x:x,y:1.5,w:0.6,h:0.6,fill:{color:'257DE0'},line:{color:'257DE0'},objectName:'num'});
 s.addText(String(i+1),{isTextBox:true,x:x,y:1.5,w:0.6,h:0.6,fontSize:16,bold:true,color:'FFFFFF',align:'center',valign:'middle',margin:0});
 s.addText([{text:t[0],options:{bold:true,fontSize:17,color:'0A2540',breakLine:true}},{text:t[1],options:{fontSize:13,color:'444444',breakLine:true}},{text:t[2],options:{fontSize:15,bold:true,color:'00A07F'}}],{isTextBox:true,x:x+0.75,y:1.35,w:2.25,h:1.3,valign:'top',margin:0});});
s.addImage({path:R+'board_run_alexnet_pass.png',x:4.0,y:2.95,w:5.3*907/598*0.75,h:5.3*0.75});
s.addNotes('Every output compared with the Python reference at every stage.');
// 11 board
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Tasks'}); T(s,'On the Nexys 4 DDR: first BOARD PASS');
s.addImage({path:R+'board_photo_pass.jpg',x:0.6,y:1.3,w:3.9,h:5.2});
s.addImage({path:R+'board_run_stride4.png',x:4.9,y:1.4,w:7.9,h:7.9*301/1077});
txt(s,['Same 5,991 cycles as simulation','9 packets, 0 CRC errors, checksum match','LEDs: clock locked, PHY ready, layer done; CRC-error LED off'],{x:4.9,y:3.9,w:7.9,h:2.4,fontSize:15});
s.addNotes('17 Dec: PC → Ethernet → 64-PE array → UART → PC.');
// 12 power
pres.addSection({title:'Evaluation'});
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Evaluation'}); T(s,'Task 5: the DDR2 interface dominates power');
s.addImage({path:R+'chart_power_breakdown.png',x:0.6,y:1.3,w:8.2,h:8.2*0.48});
card(s,9.2,1.4,3.6,1.6,'≈ 0.88 W','of 1.43 W is the DDR2 interface',C.accent2);
card(s,9.2,3.2,3.6,1.6,'< 0.15 W','PE logic, DSPs and BRAM');
cap(s,'Vivado Report Power, final build, vectorless (confidence low)',{x:0.6,y:5.4,w:8,h:0.4});
s.addNotes('This supports the paper\'s main claim: off-chip memory dominates energy.');
// 13 latency
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Evaluation'}); T(s,'Latency: plan 339 ms, simulation 375 ms, board 581 ms');
s.addImage({path:R+'chart_latency_per_layer.png',x:0.6,y:1.3,w:8.2,h:8.2*0.5});
txt(s,['+11 %: loads not overlapped with compute','+55 %: tiling into 1,752 calls (conv2 worst)','32 PEs: 22 % less power but 45 % more energy per layer'],{x:9.1,y:1.4,w:3.8,h:4.6,fontSize:15});
s.addNotes('All at 50 MHz. Wall time is ~168 s per image because of Python and UART round trips.');
// 14 comparison table
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Evaluation'}); T(s,'Eyeriss vs ours');
const hdr={bold:true,color:'FFFFFF',fill:{color:'0A2540'}};
const rows=[['','Eyeriss (JSSC 2017)','Ours (Nexys 4 DDR)'],['Technology','65 nm ASIC','Artix-7 FPGA (28 nm)'],['PEs','168 (12 × 14)','64 (8 × 8)'],['Precision','16-bit','8-bit data, 20-bit accumulators'],['Psum path','PE to PE','Column adder tree'],['Stride 4','NoC skips rows','Polyphase (4 phases)'],['Buffer / memory','108 kB GLB + DRAM','4K-word buffers + DDR2'],['Clock','200 MHz','50 MHz'],['AlexNet conv','34.7 fps, 278 mW','1.72 fps, 1.43 W'],['Efficiency','83.1 GMAC/s per W','0.79 GMAC/s per W']];
s.addTable(rows.map((r,i)=>r.map((c,j)=>({text:c,options:i==0?hdr:(j==0?{bold:true,color:'0A2540',fill:{color:'EEF4FD'}}:{})}))),{x:0.6,y:1.3,w:12.1,colW:[2.6,4.75,4.75],fontSize:14,border:{type:'solid',pt:0.75,color:'D0D7DE'},rowH:0.42});
s.addNotes('About 100x gap: FPGA vs ASIC, 4x slower clock, batch 1, DDR2 power. The RS idea itself carries over bit-exact.');
// 15 task 6
s=pres.addSlide({masterName:'CONTENT',sectionTitle:'Evaluation'}); T(s,'Task 6: zero gating vs array density on FPGAs');
s.addImage({path:R+'lab7_pe_sweep.png',x:0.6,y:1.3,w:7.6,h:7.6*1480/2700});
txt(s,['Per-PE gating adds control sets that block slice packing','Lab 7: 96 PEs place, 104 fail (3,227 control sets)','Here: 64 PEs use 30 % less energy per layer than 32','Next: SAIF power with gating on/off to find the crossover'],{x:8.5,y:1.4,w:4.3,h:5,fontSize:15});
s.addNotes('Application: solar or battery-powered edge vision.');
// 16 conclusion
pres.addSection({title:'Close'});
s=pres.addSlide({masterName:'TITLE_DARK',sectionTitle:'Close'});
s.addText('Eyeriss row stationary works bit-exact on an FPGA',{isTextBox:true,x:0.7,y:0.8,w:11.9,h:1.2,fontSize:34,bold:true,color:'FFFFFF',fontFace:'Cambria'});
s.addText([{text:'Levels A, B and C complete; Level D complete except the 4.7-hour 100-image board run',options:{bullet:true,breakLine:true}},{text:'Off-chip memory dominates power, as the paper claims',options:{bullet:true,breakLine:true}},{text:'Next: DDR2 bursts, feature maps in DDR2, double buffering, 100 MHz engine clock',options:{bullet:true,breakLine:true}},{text:'Repository: github.com/Mohameedamr/ELCT918',options:{bullet:true}}],{isTextBox:true,x:0.7,y:2.3,w:11.9,h:3.4,fontSize:20,color:'FFFFFF',paraSpaceAfter:12});
s.addText('Thank you · Questions',{isTextBox:true,x:0.7,y:5.9,w:8,h:0.6,fontSize:20,color:'8FD3FF',fontFace:'Cambria'});
(async()=>{await pres.writeFile({fileName:'/home/user/elct918/project/presentation/ELCT918_Eyeriss_presentation.pptx'});await applyTheme('/home/user/elct918/project/presentation/ELCT918_Eyeriss_presentation.pptx',THEME);console.log('done');})();
