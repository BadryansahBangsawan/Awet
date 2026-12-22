// Maskot orisinal Awet (13), digabung dari tiga kelompok.
function putaran(p,k){return p.u===undefined?p.t*k:p.u*Math.max(1,Math.round(k*p.lama))}
;(()=>{const T=f=>Boneka.tambah(h=>Object.fromEntries(Object.entries(f(h)).filter(([k,v])=>["Tobi","Luna","Sekar"].includes(v.n))));
// Kelompok 2: enam maskot orisinal (bukan karakter milik pihak lain).
T(({E,K,mix,gel})=>{
const kepala='M-57 -126C-57 -166 -34 -182 0 -182C34 -182 57 -166 57 -126C57 -100 28 -80 0 -80C-28 -80 -57 -100 -57 -126Z'
const orang={c:'#FFDCC4',g:'#E59E80',o:'#231B30',tgn2:'#FFDCC4',pipi:'#FF8C8C',mt:[26,-121],mulut:[-98,'u'],kepala}
return{
 mira:{...orang,n:'Mira',ket:'Pencari jamur',iris:'#4E8A3C',baju:'#F4E3BE',tangan:'#F4E3BE',kaki:'#7A5236',ujung:'#4F3524',kerah:false,
  belakang:s=>s.b('M-64 -150C-76 -118 -70 -92 -56 -84L-36 -96L36 -96L56 -84C70 -92 76 -118 64 -150Z','#A85A2A',[-72,-150,144,66]),
  badan:s=>{s.f('M-39 -52L39 -52L39 -10L-39 -10Z','#5E8C45');s.l('M-22 -92L-16 -50M22 -92L16 -50','#5E8C45',9)},
  depan:s=>{s.b('M-52 -144C-40 -172 40 -172 52 -144C36 -154 20 -146 6 -156C-10 -144 -34 -154 -52 -144Z','#A85A2A',[-52,-172,104,28]);s.b('M-104 -156C-104 -208 -58 -246 0 -246C58 -246 104 -208 104 -156C70 -168 -70 -168 -104 -156Z','#E4483B',[-104,-246,208,90]);for(const[x,y,r]of[[-56,-198,17],[8,-222,19],[62,-192,15],[-6,-184,9]])s.f(E(x,y,r,r*.8),'#FFF6E8')}},
 tobi:{...orang,n:'Tobi',ket:'Anak hujan',iris:'#3B5BC4',baju:'#FFD23F',tangan:'#FFD23F',kaki:'#3E4C78',ujung:'#3FA35B',kerah:false,
  belakang:s=>{for(const q of[-1,1])s.b(E(q*42,-200,25,25),'#FFD23F',[q*42-25,-225,50,50]);s.b('M-76 -122C-78 -176 -44 -202 0 -202C44 -202 78 -176 76 -122C74 -94 52 -78 36 -76L-36 -76C-52 -78 -74 -94 -76 -122Z','#FFD23F',[-76,-202,152,126])},
  badan:s=>{s.l('M0 -90L0 -18','#C99A12',5);for(const y of[-72,-52,-34])s.f(E(10,y,5),'#3B5BC4')},
  depan:s=>{for(const q of[-1,1]){s.f(E(q*42,-204,13,13),'#FFFFFF');s.f(E(q*40,-203,7,8),'#231B30')}s.b('M-52 -150C-30 -176 30 -176 52 -150C40 -142 30 -156 20 -146C10 -158 -4 -142 -14 -154C-26 -142 -40 -156 -52 -150Z','#4A2E22',[-52,-176,104,34])}},
 koko:{...orang,n:'Pak Koko',ket:'Koki',c:'#D9A07A',g:'#B4744F',tgn2:'#D9A07A',iris:'#5A3320',baju:'#FFFFFF',tangan:'#FFFFFF',kaki:'#3A3F52',ujung:'#231B30',kerah:false,
  badan:s=>{s.l('M-10 -90L-10 -30','#C9CCD8',5);for(const y of[-68,-48]){s.f(E(-22,y,5),'#3A3F52');s.f(E(4,y,5),'#3A3F52')}},
  depanBadan:s=>s.b('M-26 -88L26 -88L4 -62L-4 -62Z','#D8342C',[-26,-88,52,26]),
  depan:(s,f)=>{const x=f*.35;s.b('M-46 -164C-84 -164 -90 -214 -54 -220C-52 -250 -8 -258 6 -236C28 -256 70 -240 62 -218C92 -208 82 -164 46 -164Z','#FFFFFF',[-84,-252,168,88]);s.b('M-52 -176C-20 -184 20 -184 52 -176L54 -154C20 -162 -20 -162 -54 -154Z','#FFFFFF',[-54,-184,108,30]);for(const q of[-1,1])s.b(`M${x} -108C${x+q*14} -116 ${x+q*34} -108 ${x+q*42} -118C${x+q*40} -96 ${x+q*16} -96 ${x} -102Z`,'#3A2418',[x-42,-118,84,24],1)},mulut:[-92,'u']},
 luna:{...orang,n:'Luna',ket:'Astronaut',iris:'#7B4FD0',baju:'#E9ECF5',tangan:'#E9ECF5',tgn2:'#FF7A2F',kaki:'#E9ECF5',ujung:'#FF7A2F',kerah:false,
  belakang:(s,p)=>{s.l(`M34 -198L${48+Math.sin(gel(p,2))*3} -232`,'#9AA2BC',7,1);s.b(E(49+Math.sin(gel(p,2))*3,-236,11),'#FF7A2F',[38,-247,22,22]);s.b(E(0,-136,84,76),'#C9D2EA',[-84,-212,168,152])},
  badan:s=>{s.f('M-20 -76L20 -76L20 -46L-20 -46Z','#55608A');s.f(E(-9,-62,5),'#FF5A5A');s.f(E(9,-62,5),'#5BE08A');s.f('M-39 -36L39 -36L39 -26L-39 -26Z','#FF7A2F')},
  depan:s=>{s.b('M-56 -142C-48 -184 44 -190 56 -142C34 -150 14 -158 8 -172C-8 -150 -32 -142 -56 -142Z','#2B2250',[-56,-184,112,42]);for(const q of[-1,1])s.b(E(q*74,-126,13,22),'#FF7A2F',[q*74-13,-148,26,44]);s.l('M-60 -172Q-48 -192 -28 -198','#FFFFFF',8)}},
 bip:{n:'Bip',ket:'Robot kebun',c:'#8FD8CE',g:'#4FA59E',o:'#153A40',iris:'#FFD23F',mt:[27,-126],mulut:[-102,'u'],baju:'#5C7C8A',tangan:'#5C7C8A',tgn2:'#8FD8CE',kaki:'#35505C',ujung:'#F2A33A',kerah:false,tanpaAlis:false,
  bk:'M-38 -94L38 -94L34 -18L-34 -18Z',kepala:'M-66 -176Q-66 -188 -54 -188L54 -188Q66 -188 66 -176L66 -92Q66 -80 54 -80L-54 -80Q-66 -80 -66 -92Z',
  telinga:s=>{for(const q of[-1,1])s.b(E(q*70,-132,13,18),'#F2A33A',[q*70-13,-150,26,36])},
  badan:s=>{s.f(E(0,-58,17),'#FFF3E0');s.f('M0 -46C-16 -52 -14 -70 0 -70C14 -70 16 -52 0 -46Z','#4FAE4A')},
  motif:(s,f)=>s.f(`M${f-50} -158L${f+50} -158Q${f+56} -158 ${f+56} -150L${f+56} -102Q${f+56} -94 ${f+50} -94L${f-50} -94Q${f-56} -94 ${f-56} -102L${f-56} -150Q${f-56} -158 ${f-50} -158Z`,'#153A40'),
  depan:(s,f,p)=>{const w=Math.sin(gel(p,2))*.12;s.g({x:0,y:-188,r:w},()=>{s.l('M0 0L0 -30','#3C8C3A',8,1);s.b('M0 -26C-12 -52 -46 -52 -50 -38C-40 -18 -12 -16 0 -26Z','#6FCB55',[-50,-50,50,32]);s.b('M0 -28C8 -58 42 -62 50 -48C44 -26 16 -18 0 -28Z','#6FCB55',[0,-58,50,36])})},
  mataku:{biasa:['.LLL.','LIIIL','LIIIL','LIIIL','.LLL.'],lash:['.LLL.','LIIIL','LIIIL','LIIIL','.LLL.'],kaget:['.LLLL.','LIIIIL','LIIIIL','LIIIIL','LIIIIL','.LLLL.'],senang:['.III.','I...I'],tidur:['IIIII'],kedip:['IIIII'],fokus:['IIIII','LIIIL','.LLL.']},
  mulutku:{biasa:['I...I','.III.'],buka:['IIIII','I...I','.III.'],senang:['I.....I','.IIIII.'],kaget:['III','I.I','III'],cemas:['.III.','I...I']}},
 sekar:{...orang,n:'Sekar',ket:'Pustakawan',c:'#F1C39E',g:'#CF8F68',tgn2:'#F1C39E',iris:'#2E2A3A',baju:'#7A4FA8',tangan:'#7A4FA8',kaki:'#2F2745',ujung:'#B4433C',kerah:false,
  belakang:s=>{s.b(E(0,-206,34,30),'#2F2440',[-34,-236,68,60]);s.l('M-42 -234L44 -188','#E9B44C',9,1);s.b('M-66 -112C-76 -172 -42 -196 0 -196C42 -196 76 -172 66 -112C58 -92 48 -92 42 -100L-42 -100C-48 -92 -58 -92 -66 -112Z','#2F2440',[-72,-196,144,104])},
  badan:s=>{s.f('M-17 -96L17 -96L0 -58Z','#F6EFE0');s.l('M-18 -92L0 -56L18 -92','#53317A',6);for(const y of[-46,-30])s.f(E(0,y,5),'#E9B44C')},
  depan:(s,f)=>{s.b('M-58 -128C-62 -176 -30 -188 0 -188C30 -188 62 -176 58 -128C48 -150 30 -160 4 -164C-14 -148 -38 -144 -50 -146Z','#2F2440',[-60,-188,120,60]);for(const q of[-1,1]){const x=q*27+f;s.l(E(x,-121,20,18),'#E9B44C',5)}s.l(`M${f-7} -122L${f+7} -122`,'#E9B44C',5)}}
}})

})()
;(()=>{const T=f=>Boneka.tambah(h=>Object.fromEntries(Object.entries(f(h)).filter(([k,v])=>["Jamu","Pelita","Selam","Duri","Mendung","Bip"].includes(v.n))));
// Kelompok 3: enam maskot orisinal.
T(({E,K,mix,gel})=>{
const bulat=(x,y,w,h,r)=>`M${x+r} ${y}L${x+w-r} ${y}Q${x+w} ${y} ${x+w} ${y+r}L${x+w} ${y+h-r}Q${x+w} ${y+h} ${x+w-r} ${y+h}L${x+r} ${y+h}Q${x} ${y+h} ${x} ${y+h-r}L${x} ${y+r}Q${x} ${y} ${x+r} ${y}Z`
return{
 jamu:{n:'Jamu',ket:'Peracik jamur',c:'#FFE9C9',g:'#E0A97A',o:'#3D2016',iris:'#7A4A22',mt:[24,-117],kaki:'#FFE9C9',ujung:'#7A4A2C',tangan:'#3F9A63',tgn2:'#FFE9C9',baju:'#3F9A63',kerah:false,pipi:'#FF8C7A',
  kepala:'M-48 -138L48 -138C54 -112 50 -80 0 -80C-50 -80 -54 -112 -48 -138Z',
  badan:s=>{s.f('M-22 -80L22 -80L27 -10L-27 -10Z','#F6DDA8');s.l('M-22 -80L-30 -96M22 -80L30 -96','#F6DDA8',7);s.f(bulat(-13,-44,26,18,6),'#D9A95F')},
  depan:(s,f,p)=>{s.g({x:0,y:-140,r:Math.sin(gel(p,1.6))*.025},()=>{
    s.b('M-104 4C-104 -46 -62 -86 0 -86C62 -86 104 -46 104 4C104 16 86 18 60 10C30 2 -30 2 -60 10C-86 18 -104 16 -104 4Z','#A9552E',[-104,-86,208,104]);
    for(const[x,y,a,b]of[[-58,-34,17,12],[8,-58,21,13],[60,-28,14,11],[-14,-20,10,7]])s.f(E(x,y,a,b),'#F4D9A6');
    s.g({x:62,y:-64,r:.5},()=>{s.l('M0 6L0 -24','#2F7A48',7,1);s.b('M0 -18C-22 -20 -26 -38 -24 -44C-8 -44 2 -34 0 -18Z','#63C36B',[-26,-44,28,28]);s.b('M0 -24C18 -24 26 -40 24 -48C8 -48 -2 -38 0 -24Z','#63C36B',[0,-48,26,26])})})},
  mulut:[-97,'u']},
 pelita:{n:'Pelita',ket:'Penjaga lampu',c:'#FFE58A',g:'#F0A93A',o:'#1E2A38',iris:'#C2651A',mt:[23,-128],kaki:'#2C5F73',ujung:'#1E2A38',tangan:'#2C5F73',tgn2:'#4A8598',baju:'#2C5F73',kerah:false,pipi:'#FF8A4C',
  kepala:'M-48 -172L48 -172L60 -84L-60 -84Z',
  bk:'M-24 -94L24 -94L46 -18L-46 -18Z',
  badan:s=>{s.f('M-60 -48L60 -48L60 -36L-60 -36Z','#E9B44C');for(const y of[-80,-64])s.f(E(0,y,5.5),'#E9B44C')},
  motif:(s,f)=>{s.f('M-60 -96L60 -96L60 -82L-60 -82Z','#FFC95C')},
  depan:(s,f,p)=>{for(const q of[-1,1])s.l(`M${q*49} -170L${q*60} -87`,'#46566B',9,1);
    s.b(bulat(-68,-90,136,14,6),'#46566B',[-68,-90,136,14]);
    s.b('M-68 -170C-50 -178 -34 -196 -22 -212L22 -212C34 -196 50 -178 68 -170L68 -164L-68 -164Z','#46566B',[-68,-212,136,48]);
    s.l(E(0,-232,15,14),'#E9B44C',8,1);s.b(bulat(-16,-218,32,12,4),'#E9B44C',[-16,-218,32,12]);
    const k=Math.sin(gel(p,3))*2;for(const q of[-1,1])s.l(`M${q*(80+k)} -138L${q*(98+k)} -144M${q*(80+k)} -116L${q*(96+k)} -110`,'#FFD23F',8,1)},
  mulut:[-103,'u']},
 selam:{n:'Selam',ket:'Penyelam laut dalam',c:'#FFD9BE',g:'#E39A7C',o:'#2A1B12',iris:'#1F7FA8',mt:[21,-126],kaki:'#D8CBB0',ujung:'#5A4636',tangan:'#D8CBB0',tgn2:'#8A5A36',baju:'#D8CBB0',kerah:false,pipi:'#FF8C8C',
  kepala:E(0,-134,66,62),
  bk:'M-42 -56C-42 -86 -28 -98 0 -98C28 -98 42 -86 42 -56L40 -17L-40 -17Z',
  belakang:(s,p)=>{s.l(`M-30 -186C-70 -250 -128 -214 -108 -160C-92 -116 -112 -52 -30 -48`,'#E4572E',13,1)},
  badan:s=>{s.f('M-50 -42L50 -42L50 -31L-50 -31Z','#6B4A32');s.f(bulat(-8,-45,16,17,3),'#F2C14E')},
  motif:(s,f)=>{s.f('M-70 -200L70 -200L70 -60L-70 -60Z','#C8862F');s.f(E(-4,-139,60,57),'#E2A744');s.f(E(f*.4,-121,49,44),'#7A4A1E');s.f(E(f*.4,-121,43,38),'#FFD9BE');
    s.f(`M${f*.4-42} -131C${f*.4-30} -168 ${f*.4+30} -168 ${f*.4+42} -131C${f*.4+24} -146 ${f*.4+12} -138 ${f*.4} -147C${f*.4-12} -138 ${f*.4-26} -146 ${f*.4-42} -131Z`,'#5B2E1C');
    for(const[x,y]of[[-55,-150],[55,-150],[-55,-98],[55,-98],[0,-184]])s.f(E(x+f*.3,y,5.5),'#FFE3A0')},
  depan:(s,f)=>{s.b(bulat(-20,-208,40,18,6),'#C8862F',[-20,-208,40,18]);for(const q of[-1,1])s.b(E(q*67,-128,13,20),'#C8862F',[q*67-13,-148,26,40]);
    s.b(bulat(-46,-84,92,15,7),'#A8691F',[-46,-84,92,15]);for(const x of[-30,0,30])s.f(E(x,-76.5,4.5),'#FFE3A0');
    s.l(`M${f*.4+25} -154Q${f*.4+39} -143 ${f*.4+42} -128`,'#FFFFFF',6)},
  mulut:[-101,'u']},
 duri:{n:'Duri',ket:'Kaktus gurun',c:'#6CBF5A',g:'#2F7F4A',o:'#153D27',iris:'#3B2A14',mt:[22,-128],kaki:'#B8643C',ujung:'#5B3422',tangan:'#6CBF5A',tgn2:'#6CBF5A',baju:'#E8763A',kerah:false,pipi:'#FF5C93',
  kepala:'M-45 -84L-45 -172C-45 -204 -26 -222 0 -222C26 -222 45 -204 45 -172L45 -84C30 -76 -30 -76 -45 -84Z',
  bk:'M-22 -96L22 -96L62 -30L40 -34L22 -16L0 -30L-22 -16L-40 -34L-62 -30Z',
  belakang:(s,p)=>{s.b('M-30 -116L-64 -116Q-92 -116 -92 -144L-92 -172Q-92 -188 -76 -188Q-60 -188 -60 -172L-60 -150Q-60 -144 -54 -144L-30 -144Z','#6CBF5A',[-92,-188,62,72]);
    s.b('M30 -100L66 -100Q92 -100 92 -126L92 -140Q92 -155 77 -155Q62 -155 62 -140L62 -132Q62 -126 56 -126L30 -126Z','#6CBF5A',[30,-155,62,55])},
  badan:s=>{s.f('M-66 -62L66 -62L66 -50L-66 -50Z','#FFE08A');s.f('M-66 -44L66 -44L66 -36L-66 -36Z','#2E8C8A')},
  motif:(s,f)=>{for(const x of[-34,34])s.l(`M${x+f*.3} -204L${x+f*.3} -150M${x+f*.3} -112L${x+f*.3} -90`,'#4FA34D',5);
    for(const[x,y]of[[-14,-196],[16,-178],[-30,-168],[30,-200],[-32,-96],[33,-99],[-76,-160],[76,-130]])s.l(`M${x+f} ${y}l5 -5`,'#FFF6C9',5)},
  depan:(s,f,p)=>{s.g({x:24,y:-216,r:.2+Math.sin(gel(p,2))*.08},()=>{for(let i=0;i<5;i++){const a=i*1.2566-1.5708;s.b(E(Math.cos(a)*15,Math.sin(a)*15-4,12.5),'#FF5C93',[Math.cos(a)*15-12,Math.sin(a)*15-16,25,25])}s.b(E(0,-4,10),'#FFD23F',[-10,-14,20,20])})},
  mulut:[-104,'u']},
 mendung:{n:'Mendung',ket:'Awan hujan',c:'#DCE8FA',g:'#93AEDB',o:'#27335C',iris:'#3457B8',mt:[27,-126],kaki:'#8FA8D8',ujung:'#E0483C',tangan:'#FFD12E',tgn2:'#DCE8FA',baju:'#FFD12E',kerah:false,pipi:'#FF93A8',
  kepala:'M-62 -88C-92 -86 -100 -128 -72 -136C-90 -168 -58 -198 -32 -180C-28 -216 26 -220 34 -184C58 -204 94 -174 72 -142C102 -134 94 -86 62 -88C42 -72 16 -76 0 -84C-18 -72 -46 -74 -62 -88Z',
  bk:'M-26 -96L26 -96L46 -18Q0 -10 -46 -18Z',
  badan:s=>{s.l('M0 -92L0 -12','#D99A12',5);for(const y of[-66,-46])s.f(E(10,y,5.5),'#27335C')},
  motif:(s,f)=>{s.l('M-56 -170Q-48 -182 -36 -176','#FFFFFF',8);s.l('M-12 -198Q2 -208 18 -198','#FFFFFF',8)},
  depan:(s,f,p)=>{for(const[q,y,d]of[[-1,-196,0],[1,-204,.5],[-1,-150,.8]]){const x=q*112,v=y+((putaran(p,.6)+d)%1)*14;s.b(`M${x} ${v-18}C${x+4} ${v-8} ${x+11} ${v-2} ${x+11} ${v+5}C${x+11} ${v+19} ${x-11} ${v+19} ${x-11} ${v+5}C${x-11} ${v-2} ${x-4} ${v-8} ${x} ${v-18}Z`,'#4DA6FF',[x-11,v-18,22,34])}},
  mulut:[-102,'u']},
 bip:{n:'Bip',ket:'Robot radio',c:'#48C3B5',g:'#1F7F86',o:'#12323A',iris:'#8CFFB0',mt:[24,-134],kaki:'#8A97A8',ujung:'#F06449',tangan:'#8A97A8',tgn2:'#F06449',baju:'#F2EBDD',kerah:false,
  kepala:bulat(-74,-180,148,98,20),
  bk:bulat(-34,-90,68,73,12),
  telinga:(s,p)=>{s.g({x:-40,y:-178,r:-.35+Math.sin(gel(p,2.4))*.08},()=>{s.l('M0 0L0 -52','#8A97A8',8,1);s.b(E(0,-58,11),'#F06449',[-11,-69,22,22])});for(const q of[-1,1])s.b(bulat(q>0?68:-90,-148,22,36,7),'#F06449',[q>0?68:-90,-148,22,36])},
  badan:s=>{for(const y of[-52,-40,-28])s.l(`M-22 ${y}L8 ${y}`,'#8A97A8',5);s.f(E(22,-30,7),'#F06449')},
  motif:(s,f)=>{s.f(bulat(-58+f*.4,-167,116,56,14),'#12323A');s.f(bulat(-52+f*.4,-107,104,19,6),'#F2EBDD');s.cap(['K..K..K..K..K..K..K..K','K..K..K..K..K..K..K..K'],f*.4,-97.5,{K:'#1F7F86'})},
  depan:s=>{s.b(E(46,-184,13,8),'#F2C14E',[33,-192,26,16])},
  mataku:{biasa:['.III.','IIIII','IIWII','IIIII','.III.'],fokus:['IIIII','IIWII','IIIII'],kaget:['.IIIII.','IIIIIII','IIWWIII','IIIIIII','IIIIIII','.IIIII.'],senang:['.III.','I...I','I...I'],tidur:['IIIII'],kedip:['IIIII']},
  mulutku:{biasa:['I.....I','.IIIII.'],buka:['IIIIIII','I.....I','IIIIIII'],senang:['I.....I','IIIIIII','.IIIII.'],kaget:['III','I.I','III'],cemas:['.IIIII.','I.....I']},tanpaAlis:true,
  mulut:[-118,'u']}
}})

})()
;(()=>{const T=f=>Boneka.tambah(h=>Object.fromEntries(Object.entries(f(h)).filter(([k,v])=>["Sengat","Ki Ombak","Tala","Bang Adon"].includes(v.n))));
// Kelompok 4: enam maskot orisinal (nama, bentuk dan warna sendiri).
T(({E,K,mix,gel})=>{
const muka='M-57 -126C-57 -166 -34 -182 0 -182C34 -182 57 -166 57 -126C57 -100 28 -80 0 -80C-28 -80 -57 -100 -57 -126Z'
const orang={c:'#FFDCC4',g:'#E59E80',mt:[26,-122],tgn2:'#FFDCC4',pipi:'#FF8C8C',kepala:muka,mulut:[-98,'u'],kerah:false}
return{
 // peternak lebah: topi jerami lebar, antena lebah, sayap kecil, baju garis
 sengat:{...orang,n:'Sengat',ket:'Peternak lebah',o:'#3A2410',iris:'#7A4A12',baju:'#FFC728',tangan:'#FFC728',kaki:'#3A2F2A',ujung:'#7A4A24',
  belakang:(s,p)=>{const w=Math.sin(gel(p,6))*.1;for(const q of[-1,1])s.g({x:q*30,y:-72,r:q*w,sx:q},()=>s.b('M0 0C18 -38 70 -46 80 -22C88 0 54 14 0 8Z','#CDEFFF',[0,-40,84,52]));s.b('M-60 -130C-66 -176 -34 -192 0 -192C34 -192 66 -176 60 -130C68 -108 64 -94 50 -88L-50 -88C-64 -94 -68 -108 -60 -130Z','#8A4A20',[-68,-192,136,104])},
  badan:s=>{for(const y of[-72,-48])s.f(`M-42 ${y}L42 ${y}L42 ${y+12}L-42 ${y+12}Z`,'#3A2F2A')},
  depan:(s,f,p)=>{const x=f*.3,w=Math.sin(gel(p,2.4))*4;s.b(`M${-58} -140C-52 -166 -30 -172 0 -170C30 -172 52 -166 58 -140C40 -150 ${26+x} -144 ${16+x} -154C${2+x} -142 -24 -142 -32 -156C-38 -146 -48 -144 -58 -140Z`,'#8A4A20',[-58,-172,116,32]);
   for(const q of[-1,1]){s.l(`M${q*22} -198Q${q*30} -228 ${q*44+w} -232`,'#3A2410',7);s.b(E(q*46+w,-234,12,12),'#3A2410',[q*46-12,-246,24,24])}
   s.b('M-56 -164C-56 -200 -30 -214 0 -214C30 -214 56 -200 56 -164Z','#F2C25B',[-56,-214,112,50]);s.f('M-55 -180L55 -180L56 -168L-56 -168Z','#3A2410');s.b(E(0,-163,92,13),'#F2C25B',[-92,-176,184,26])}},
 // pelaut tua: kupluk merah berpompom, janggut putih lebar, sweter biru laut
 ombak:{...orang,n:'Ki Ombak',ket:'Penjaga mercusuar',c:'#F2B893',g:'#C97A58',tgn2:'#F2B893',o:'#14223F',iris:'#2D6E9E',baju:'#1F4E8C',tangan:'#1F4E8C',kaki:'#2B3550',ujung:'#22262F',pipi:'#F07C6A',mulut:[-101,'u'],
  badan:s=>{s.f('M-42 -34L42 -34L42 -10L-42 -10Z','#2B3550');s.l('M-37 -56Q0 -48 37 -56','#F4F1E8',7)},
  motif:(s,f)=>{const x=f*.4;s.f(`M-62 -130L-48 -126C-44 -104 ${-24+x} -112 ${x} -108C${24+x} -112 44 -104 48 -126L62 -130L62 -70L-62 -70Z`,'#F4F7FA')},
  telinga:s=>{s.b('M-62 -124C-70 -92 -56 -76 -40 -76C-36 -58 -16 -56 -8 -66C0 -54 18 -56 24 -70C40 -62 58 -76 54 -90C68 -94 70 -110 62 -124Z','#F4F7FA',[-70,-124,140,68])},
  depan:(s,f,p)=>{const x=f*.4,y=-108;s.b(`M${x} ${y-4}C${x+12} ${y-12} ${x+30} ${y-6} ${x+36} ${y+6}C${x+22} ${y+10} ${x+8} ${y+6} ${x} ${y+2}C${x-8} ${y+6} ${x-22} ${y+10} ${x-36} ${y+6}C${x-30} ${y-6} ${x-12} ${y-12} ${x} ${y-4}Z`,'#FFFFFF',[x-36,y-12,72,22]);
   for(const q of[-1,1])s.l(`M${q*14+f} -141L${q*38+f} -143`,'#FFFFFF',8);
   const w=Math.sin(gel(p,2))*4;s.b('M-60 -148C-64 -198 -34 -218 0 -218C34 -218 64 -198 60 -148Z','#D63A32',[-60,-218,120,70]);s.b('M-64 -164Q0 -178 64 -164L63 -144Q0 -158 -63 -144Z','#A62630',[-64,-176,128,32]);s.b(E(w,-228,19,17),'#F4F7FA',[-19,-245,38,34])},
  mulutku:{biasa:[],senang:['KRRRK','.KKK.'],buka:['KKKKK','KRRRK','.KKK.'],kaget:['KKK','KRK','KKK'],cemas:['.KK.','K..K']}},
 // penyelam: helm kuningan bulat berjendela, baju selam, pemberat
 palung:{...orang,n:'Palung',ket:'Penyelam laut dalam',o:'#3B2616',iris:'#12877E',baju:'#8E9B6A',tangan:'#8E9B6A',tgn2:'#B9642E',kaki:'#6F7C52',ujung:'#4A4F59',mt:[22,-126],pipi:'#FF8C8C',mulut:[-104,'u'],
  kepala:E(0,-132,66,55),c:'#E0A038',g:'#A86418',gl:{'#E0A038':'#B4701E'},
  belakang:(s,p)=>{for(const q of[-1,1])s.b(K(q*42,-92,q*42,-36,24),'#C0462F',[q*42-12,-104,24,80]);const w=Math.sin(gel(p,2))*5;s.l(`M40 -176C82 -212 ${110+w} -180 ${100+w} -130C96 -104 80 -92 56 -84`,'#4A4F59',12,1)},
  badan:s=>{s.f('M-42 -38L42 -38L42 -26L-42 -26Z','#4A3524');s.f('M-9 -41L9 -41L9 -23L-9 -23Z','#E0A038')},
  depanBadan:s=>{s.b('M-42 -90Q0 -108 42 -90L36 -72Q0 -84 -36 -72Z','#E0A038',[-42,-108,84,36]);for(const x of[-24,0,24])s.f(E(x,x?-83:-88,5,5),'#7A4712')},
  telinga:s=>{for(const q of[-1,1])s.b(E(q*68,-130,15,22),'#B9642E',[q*68-15,-152,30,44]);s.b('M-18 -182L18 -182L14 -204L-14 -204Z','#B9642E',[-18,-204,36,22]);s.b(E(0,-206,20,8),'#E0A038',[-20,-214,40,16])},
  motif:(s,f)=>{const x=f*.3;s.f(E(x,-124,52,42),'#8A5014');s.f(E(x,-124,45,35),'#FFDCC4');s.f(`M${x-45} -132C${x-40} -156 ${x-14} -162 ${x+8} -158C${x+28} -156 ${x+42} -146 ${x+45} -132C${x+30} -142 ${x+18} -138 ${x+8} -148C${x-6} -136 ${x-28} -140 ${x-45} -132Z`,'#2E6E73');for(const q of[-1,1])s.f(E(x+q*33,-108,8,5),'#FF9C8C')},
  depan:(s,f)=>{for(const[x,y]of[[-46,-166],[46,-166],[-52,-96],[52,-96]])s.f(E(x,y,6,6),'#7A4712');s.l('M-32 -172Q-10 -183 14 -181','#FFE9A8',7)},pipi:undefined},
 // pencari jamur: tudung jamur raksasa, jubah hijau
 cendawan:{...orang,n:'Cendawan',ket:'Peri hutan',o:'#3B1420',iris:'#3F8F4A',baju:'#F3E3BE',tangan:'#4E9B57',kaki:'#7A5236',ujung:'#5A3A26',
  belakang:(s,p)=>{const w=Math.sin(gel(p,1.8))*4;s.b(`M-34 -94L34 -94C50 -70 62 -46 ${70+w} -18L44 -28L24 -14L0 -26L-24 -14L-44 -28L${-70+w} -18C-62 -46 -50 -70 -34 -94Z`,'#3E7F4A',[-70,-94,140,80])},
  badan:s=>{s.f('M-42 -96L-12 -96L-18 -10L-42 -10Z','#4E9B57');s.f('M42 -96L12 -96L18 -10L42 -10Z','#4E9B57');s.f('M-42 -40L42 -40L42 -30L-42 -30Z','#7A5236')},
  depanBadan:s=>{s.b(E(0,-80,9,9),'#F2C25B',[-9,-89,18,18])},
  telinga:s=>{for(const q of[-1,1])s.b(`M${q*50} -148C${q*72} -130 ${q*66} -108 ${q*74} -94C${q*56} -90 ${q*46} -100 ${q*46} -116Z`,'#F08A3C',[q>0?46:-74,-148,28,58])},
  depan:(s,f)=>{const x=f*.3;s.b(`M-58 -136C-50 -168 50 -168 58 -136C${40+x} -140 ${28+x} -146 ${20+x} -156C${8+x} -142 -18 -140 -30 -154C-36 -144 -46 -138 -58 -136Z`,'#F08A3C',[-58,-168,116,32]);
   s.b('M-106 -158C-108 -210 -60 -250 0 -250C60 -250 108 -210 106 -158C96 -146 70 -156 0 -158C-70 -156 -96 -146 -106 -158Z','#E0393B',[-108,-250,216,104]);
   for(const[a,b,r,t]of[[-58,-206,20,17],[8,-228,23,15],[62,-192,18,19],[-10,-184,13,11],[-92,-170,10,11],[96,-166,7,9]])s.f(E(a,b,r,t),'#FFF4E0')}},
 // ahli bintang: topi kerucut bengkok, kacamata bulat, jubah berbintang
 bintara:{...orang,n:'Tala',ket:'Ahli bintang',c:'#B9774F',g:'#8A4E30',tgn2:'#B9774F',o:'#1E1238',iris:'#2A1606',baju:'#4A2E8F',tangan:'#4A2E8F',kaki:'#35206B',ujung:'#F2C230',pipi:'#E0605A',
  belakang:(s,p)=>{const w=Math.sin(gel(p,1.6))*3;s.b(`M-56 -146C-80 -120 -70 -96 ${-86+w} -74C-70 -62 -52 -70 -46 -84L46 -84C52 -70 70 -62 ${86+w} -74C70 -96 80 -120 56 -146Z`,'#E8ECF6',[-86,-146,172,84])},
  badan:s=>{s.f('M-10 -96L10 -96L16 -10L-16 -10Z','#2FB6B0');s.cap(['.Y.','YYY','.Y.'],-27,-56,{Y:'#FFD84A'});s.f(E(-26,-34,6,6),'#FFD84A');s.f(E(28,-72,6,6),'#FFD84A')},
  depan:(s,f,p)=>{const x=f*.3,w=Math.sin(gel(p,2))*4;s.b(`M-59 -130C-58 -176 58 -176 59 -130C${46+x} -144 ${36+x} -150 ${30+x} -156C${8+x} -142 -30 -142 -59 -130Z`,'#E8ECF6',[-59,-176,118,46]);
   for(const q of[-1,1])s.l(E(q*26+f,-122,19,18),'#F2C230',5);s.l(`M${f-8} -125L${f+8} -125`,'#F2C230',5);
   s.b(`M-58 -168C-40 -196 -28 -228 2 -246C30 -256 66 -248 ${82+w} -218C62 -228 46 -226 36 -216C40 -198 48 -182 58 -168Z`,'#4A2E8F',[-58,-254,140,86]);s.b(E(0,-167,84,12),'#4A2E8F',[-84,-179,168,24]);s.f('M-52 -184L52 -184L58 -173L-58 -173Z','#2FB6B0');
   s.b('M0 -232L6 -218L21 -217L9 -207L13 -192L0 -201L-13 -192L-9 -207L-21 -217L-6 -218Z','#FFD84A',[-21,-232,42,40]);s.b(E(84+w,-212,10,10),'#FFD84A',[74+w,-222,20,20])}},
 // pembuat roti: topi koki mengembang, kumis keriting, celemek
 adon:{...orang,n:'Bang Adon',ket:'Tukang roti',c:'#E8B088',g:'#B97455',tgn2:'#E8B088',o:'#3A1E22',iris:'#3A2010',baju:'#E8574A',tangan:'#E8574A',kaki:'#4A5A78',ujung:'#5A3A2A',mulut:[-94,'u'],
  badan:s=>{s.f('M-24 -78L24 -78L30 -10L-30 -10Z','#FFF6E8');s.l('M-22 -78L-30 -96M22 -78L30 -96','#FFF6E8',7);s.l('M-14 -48L14 -48','#D9A46A',5)},
  depanBadan:s=>s.b('M-28 -92L28 -92L0 -68Z','#2FA39A',[-28,-92,56,24]),
  telinga:s=>{for(const q of[-1,1]){s.b(E(q*58,-124,11,14),'#E8B088',[q*58-11,-138,22,28]);s.b(E(q*55,-146,13,20),'#4A2A1E',[q*55-13,-166,26,40])}},
  depan:(s,f,p)=>{const x=f*.4,y=-105,w=Math.sin(gel(p,2))*3;s.b(`M${x} ${y-5}C${x+16} ${y-12} ${x+26} ${y+6} ${x+38} ${y-4}C${x+42} ${y-10} ${x+38} ${y-16} ${x+34} ${y-12}C${x+40} ${y-26} ${x+56} ${y-12} ${x+46} ${y+2}C${x+34} ${y+18} ${x+10} ${y+8} ${x} ${y+1}C${x-10} ${y+8} ${x-34} ${y+18} ${x-46} ${y+2}C${x-56} ${y-12} ${x-40} ${y-26} ${x-34} ${y-12}C${x-38} ${y-16} ${x-42} ${y-10} ${x-38} ${y-4}C${x-26} ${y+6} ${x-16} ${y-12} ${x} ${y-5}Z`,'#4A2A1E',[x-52,y-22,104,34]);
   for(const q of[-1,1])s.l(`M${q*14+f} -141Q${q*26+f} -147 ${q*38+f} -141`,'#4A2A1E',7);
   s.g({x:0,y:-171,r:w*.01},()=>{s.b('M-48 8L-48 -22C-90 -20 -90 -72 -46 -66C-40 -82 -14 -82 0 -70C16 -84 44 -80 46 -64C90 -70 92 -20 48 -22L48 8Z','#FFF6E8',[-86,-80,172,88]);s.l('M-24 -24L-24 -6M0 -30L0 -6M24 -24L24 -6','#D8CBB8',5)});s.b('M-52 -176Q0 -186 52 -176L52 -160Q0 -170 -52 -160Z','#FFF6E8',[-52,-184,104,26])},
  mulutku:{biasa:[],senang:['KRRRK','.KKK.'],buka:['KKKKK','KRRRK','.KKK.'],kaget:['KKK','KRK','KKK'],cemas:['.KK.','K..K']}}
}})

})()
