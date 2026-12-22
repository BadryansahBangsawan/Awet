// Maskot Awet: satu rangka, banyak karakter, tiga gaya gambar. Titik 0,0 di telapak kaki, y ke atas negatif.
const Boneka=(()=>{
const E=(x,y,a,b=a)=>`M${x-a} ${y}A${a} ${b} 0 1 1 ${x+a} ${y}A${a} ${b} 0 1 1 ${x-a} ${y}Z`
const K=(x,y,X,Y,w)=>{const L=Math.hypot(X-x,Y-y)||1,r=w/2,a=-(Y-y)/L*r,b=(X-x)/L*r;return`M${x+a} ${y+b}A${r} ${r} 0 0 1 ${x-a} ${y-b}L${X-a} ${Y-b}A${r} ${r} 0 0 1 ${X+a} ${Y+b}Z`}
const mix=(h,k,q)=>{const p=s=>[1,3,5].map(i=>parseInt(s.slice(i,i+2),16)),A=p(h),B=p(k);return'#'+A.map((v,i)=>Math.round(v+(B[i]-v)*q).toString(16).padStart(2,'0')).join('')}
const BK='M-39 -52C-39 -80 -25 -96 0 -96C25 -96 39 -80 39 -52C39 -27 25 -17 0 -17C-25 -17 -39 -27 -39 -52Z'
const D={
 oyen:{n:'Oyen',ket:'Kucing',c:'#F7993B',g:'#C75B1C',o:'#5B2811',iris:'#3E9E6B',mt:[28,-124],kaki:'#F7993B',ujung:'#FFF3E0',tangan:'#F7993B',pipi:'#FF7F66',
  kepala:'M-68 -124C-69 -168 -36 -187 0 -187C36 -187 69 -168 68 -124C67 -92 38 -80 0 -80C-38 -80 -67 -92 -68 -124Z',
  belakang:(s,p)=>{s.g({x:30,y:-34,r:.12+Math.sin(gel(p,2.1))*.16},()=>{s.b('M-4 6C30 14 52 -4 48 -34C46 -50 30 -52 29 -40C28 -30 34 -14 4 -12C-8 -12 -12 2 -4 6Z','#F7993B',[-4,-52,56,60]);s.f('M48 -34C46 -50 30 -52 29 -40C28.500 -35 30 -31 30 -27C36 -26 43 -28 48 -31Z','#FFF3E0')})},
  telinga:(s,p)=>{for(const q of[-1,1])s.g({x:q*42,y:-164,sx:q,r:q*(p.telinga||0)},()=>{s.b('M-24 8C-20 -14 -2 -36 13 -48C20 -52 26 -48 27 -40C30 -22 30 -2 24 18Z','#F7993B',[-24,-50,54,68]);s.f('M-6 4C-2 -10 6 -22 15 -31C19 -20 20 -6 18 8Z','#FFB7A3')})},
  badan:s=>s.f('M-22 -50C-22 -72 -12 -82 0 -82C12 -82 22 -72 22 -50C22 -30 12 -21 0 -21C-12 -21 -22 -30 -22 -50Z','#FFF3E0'),
  motif:(s,f)=>{s.f('M-7 -188C-7 -176 -5 -166 0 -160C5 -166 7 -176 7 -188Z','#D96F22');s.f('M-28 -186C-27 -176 -24 -169 -19 -165C-16 -170 -15 -180 -16 -189Z','#D96F22');s.f('M28 -186C27 -176 24 -169 19 -165C16 -170 15 -180 16 -189Z','#D96F22');for(const q of[-1,1]){s.f(`M${q*70} -128C${q*62} -128 ${q*56} -126 ${q*51} -122C${q*56} -119 ${q*62} -118 ${q*70} -118Z`,'#D96F22');s.f(`M${q*68} -110C${q*61} -111 ${q*56} -110 ${q*52} -107C${q*56} -103 ${q*60} -101 ${q*65} -101Z`,'#D96F22')}s.f(E(f-10,-103,15,12),'#FFF3E0');s.f(E(f+10,-103,15,12),'#FFF3E0')},
  hidung:(s,f)=>s.f(`M${f-6} -113Q${f} -117 ${f+6} -113Q${f+4} -107 ${f} -106Q${f-4} -107 ${f-6} -113Z`,'#E8604F'),mulut:[-103,'w']}}
// daftar gambar -> s.f isi, s.l garis, s.b bagian badan (ikut gaya), s.g kelompok
function susun(id,gaya,p){const d=D[id],out=[],px=gaya==='pixel',st=gaya==='stiker',an=gaya==='anime',O=d.o,lw=st?6.5:3.4
 const s={f:(d,c,a)=>out.push({k:'f',d,c,a}),l:(d,c,w,ol)=>{if(px)return out.push({k:'l',d,c,w:Math.max(w,3.8)*(ol?1.15:1),id:ol?1:0});if(ol&&gaya!=='lembut')out.push({k:'l',d,c:O,w:w+lw*1.700});out.push({k:'l',d,c,w});},
  g:(g,fn)=>{out.push({k:'(',g});fn();out.push({k:')'})},
  cap:(rows,x,y,warna)=>px&&out.push({k:'cap',rows,x,y,warna}),
  b:(d2,c,box,tipis)=>{const cr=['#FFFFFF','#FFF3E0','#FFF6E8'].includes(c),gl=d.gl?.[c]||(c===d.c&&!cr?mix(c,d.g,.62):c==='#C98B55'?mix(c,'#5B2811',.5):mix(c,'#3B1E6B',cr?.17:.3)),tr=mix(c,'#FFFFFF',.34);if(px)return out.push({k:'c',d:d2,c,g:gl,id:tipis?2:1});if(gaya!=='lembut'&&!tipis)out.push({k:'l',d:d2,c:O,w:lw*2});if(st)out.push({k:'f',d:d2,c});else if(an)out.push({k:'c',d:d2,c,g:gl});else out.push({k:'r',d:d2,c,box,g:gl,tr})}}
 const f=p.arah*11,jalan=p.jalan||0,a=p.ph||0,ay=Math.sin(a)*.62*jalan,naik=Math.abs(Math.cos(a))*5*jalan,duduk=p.duduk||0,tb=-naik+duduk*17+(p.napas||0),em=p.emosi||'biasa'
 const lengan=(q,r)=>s.g({x:q*(r>=1.5?44:31),y:-80+tb,r:-q*r,sx:r>=1.5?1.12:1,sy:r>=1.5?1.12:1},()=>{s.b(K(0,0,q*5,31,20),d.tangan,[-14,-10,28,52]);s.b(E(q*5.500,34,9.800),d.tgn2||d.tangan,[q*5-10,24,20,20],1)})
 const kaki=(q,r)=>{const o=p.kaki?.[q<0?0:1];if(o&&duduk<=.5){const[dx,up]=o;s.b(K(q*18,-30,q*18+dx,-12-up,23),d.kaki,[q*18+dx-12,-42,24,42]);s.b(E(q*18+dx+q*2+p.arah*2,-8-up,14.500,8.500),d.ujung,[q*18+dx-14,-16-up,28,17]);return}if(duduk>.5){s.b(K(q*18,-20,q*25,-9,24),d.kaki,[q*22-14,-32,28,34]);s.b(E(q*28,-9,14,11),d.ujung,[q*28-14,-20,28,22])}else s.g({x:q*18,y:-30-naik*.4,r},()=>{s.b(K(0,0,0,18,23),d.kaki,[-12,-12,24,42]);s.b(E(p.arah*4*jalan+q*2,22+naik*.4-Math.max(0,q*Math.sin(a+1.2))*5*jalan,14.500,8.500),d.ujung,[-14,14,28,17])})}
 const la=p.lenganK??(.22+ay*.9),ra=p.lenganN??(.22-ay*.9)
 s.g({x:0,y:-(p.angkat||0),sx:(2-(p.gep??1)),sy:p.gep??1,r:p.miring||0},()=>{
  s.g({x:0,y:tb+(id==='oyen'?0:p.angguk||0)},()=>d.belakang?.(s,p));if(!duduk){kaki(-1,-ay);kaki(1,ay)}
  if(la<1.500)lengan(-1,la);if(ra<1.500)lengan(1,ra)
  s.g({x:0,y:tb},()=>{const bk=d.bk||BK;s.b(bk,d.baju||d.c,[-39,-96,78,79]);out.push({k:'[',d:bk});d.badan(s,p);out.push({k:']'})
   if(d.baju&&d.kerah!==false)s.b('M-30 -84C-30 -98 -16 -96 0 -96C16 -96 30 -98 30 -84C26 -74 12 -76 0 -76C-12 -76 -26 -74 -30 -84Z',d.baju,[-30,-98,60,24])
   // toples kecil: isinya sisa kuota
   if(d.depanBadan)d.depanBadan(s,p)
   const awal=out.length;if(p.toples!==false)s.g({x:d.toples?.x||0,y:d.toples?.y||0,sx:d.toples?.s||1,sy:d.toples?.s||1},()=>{const J='M-9 -70L9 -70L9 -66C17 -63 20 -56 20 -48C20 -36 12 -29 0 -29C-12 -29 -20 -36 -20 -48C-20 -56 -17 -63 -9 -66Z',y=-30-(p.lv??62)/100*34,w=p.air||'#58CDEB';s.l(d.tali===false?'M0 -70':'M-27 -90Q-20 -76 -9 -70M27 -90Q20 -76 9 -70',st||an?O:'#8A4A2A',st?4.500:3);if(px)out.push({k:'c',d:J,c:'#E9F6FA',g:'#E9F6FA',id:1});else s.f(J,'#FFFFFF');out.push({k:'[',d:J});s.f(J,'#E9F6FA');s.f(`M-24 -20L-24 ${y}Q-12 ${y-3*(p.riak??1)*Math.sin(gel(p,3))} 0 ${y}T24 ${y}L24 -20Z`,w);s.f(E(-10,-52,3.500,7),'#FFFFFF',.85);out.push({k:']'});if(!px)out.push({k:'l',d:J,c:gaya==='lembut'?'#FFFFFF':O,w:st?4.500:3});s.b(K(-7,-71,7,-71,8),'#C98B55',[-11,-75,22,8])});for(let i=awal;i<out.length;i++)out[i].toples=1})
  if(duduk){kaki(-1,0);kaki(1,0)}
  s.g({x:0,y:tb*1.150+(p.angguk||0),r:p.miringK||0,px:0,py:-88},()=>{d.telinga?.(s,p);s.b(d.kepala,d.c,[-70,-187,140,107]);out.push({k:'[',d:d.kepala});d.motif?.(s,f,p)
   if(d.pipi)for(const q of[-1,1])s.f(E(q*(d.mt[0]+13)+f*.8,d.mt[1]+17,9.500,6),px?mix(d.c,d.pipi,.6):d.pipi,px?1:.42);out.push({k:']'})
   if(d.depan)d.depan(s,f,p);if(px)out.push({k:'muka',f,em,p,d});else{d.hidung?.(s,f);wajah(s,d,gaya,p,f,em)}})
  if(p.laptop){const y=-26+tb;s.b(`M-41 ${y-46}Q-41 ${y-53} -34 ${y-53}L34 ${y-53}Q41 ${y-53} 41 ${y-46}L41 ${y}L-41 ${y}Z`,'#D9DCE3',[-41,y-53,82,53]);s.cap(['..K..','..K..','.KKK.','KWKKK','KKKKK','.KKK.'],0,y-27,{K:'#1F9BC9',W:'#FFFFFF'});s.b(K(-47,y+2,47,y+2,7),'#B4B8C2',[-50,y-2,100,7])}
  if(la>=1.500)lengan(-1,la);if(ra>=1.500)lengan(1,ra)
  if(p.laptop){const y=-74+tb;for(const q of[-1,1])s.b(E(q*30,y-Math.max(0,Math.sin(gel(p,17)+q*1.500))*5,10,8),d.tgn2||d.tangan,[q*30-10,y-8,20,16])}
  if(p.sapu!==undefined)s.g({x:42,y:-50+(p.sapuY||0)+tb,r:p.sapu},()=>{s.b(K(0,-42,0,34,6),'#B9793F',[-3,-42,6,78]);s.b('M-9 32L9 32L18 56Q0 62 -18 56Z','#FFCB57',[-18,32,36,28]);s.l('M-6 42L-9 54M0 42L0 56M6 42L9 54','#C98E22',2);s.b(E(0,2,9.500),d.tgn2||d.tangan,[-9,-7,19,19])})
 });return p.hanyaToples?out.filter(o=>o.toples||'()'.includes(o.k)):out}
function wajah(s,d,gaya,p,f,em){const[mx,my]=d.mt,L=p.lirik||[0,0],I=gaya==='anime'||d.ket==='Anime'&&gaya!=='stiker',tt=em==='tidur',sn=em==='senang',kd=p.kedip&&!sn&&!tt,G=gaya==='stiker'?5:4
 for(const q of[-1,1]){const x=q*mx+f,y=my
  if(tt||kd)s.l(`M${x-9} ${y}Q${x} ${y+8} ${x+9} ${y}`,d.o,G);else if(sn)s.l(`M${x-10} ${y+4}Q${x} ${y-11} ${x+10} ${y+4}`,d.o,G+.5)
  else{const k=em==='kaget'?1.14:1
   if(I){const a=11.500*k,b=15.500*k*(d.sayu?.72:1),ox=L[0]*2.500,oy=L[1]*2;s.f(E(x,y,a+1,b+1),'#FFFFFF');s.f(E(x+ox,y+oy,a-1,b-.5),mix(d.iris,'#120A24',.45));s.f(`M${x+ox-a+1.500} ${y+oy+1}Q${x+ox} ${y+oy-5} ${x+ox+a-1.500} ${y+oy+1}Q${x+ox+a-3} ${y+oy+b-1.500} ${x+ox} ${y+oy+b-1.500}Q${x+ox-a+3} ${y+oy+b-1.500} ${x+ox-a+1.500} ${y+oy+1}Z`,d.iris);s.f(E(x+ox,y+oy+b*.55,a*.52,b*.26),mix(d.iris,'#FFFFFF',.55));s.f(E(x+ox,y+oy,a*.4,b*.42),'#1A1030');s.f(E(x+ox-3.800,y+oy-b*.4,3.900,4.600)+E(x+ox+4,y+oy+b*.36,2),'#FFFFFF');if(d.sayu)s.l(`M${x-a-3} ${y-b*.72}L${x+a+3} ${y-b*.72}`,d.o,4.200);else s.l(`M${x-a} ${y-b*.5}Q${x} ${y-b*1.450} ${x+a} ${y-b*.5}`,d.o,d.ket==='Anime'?4.200:3.200);if(d.ket==='Anime')s.l(q<0?`M${x-a} ${y-b*.5}L${x-a-4.500} ${y-b*.62}`:`M${x+a} ${y-b*.5}L${x+a+4.500} ${y-b*.62}`,d.o,3)}
   else{const a=(gaya==='stiker'?7.500:8.500)*k,b=(gaya==='stiker'?10:10.500)*k*(d.sayu?.74:1),ox=L[0]*3,oy=L[1]*2.500;s.f(E(x+ox,y+oy,a,b),mix(d.o,'#000000',.45));s.f(E(x+ox-2.500,y+oy-b*.36,3,3.300)+(gaya==='stiker'?'':E(x+ox+3,y+oy+b*.38,1.500)),'#FFFFFF');if(d.sayu)s.l(`M${x-a-3} ${y-b*.8}L${x+a+3} ${y-b*.8}`,d.o,3.600)}}
  if(em==='cemas')s.l(`M${x-q*8} ${y-23}L${x+q*8} ${y-18}`,d.o,G-.5);if(em==='fokus')s.l(`M${x-q*8} ${y-18}L${x+q*8} ${y-22}`,d.o,G-.5)}
 const[y,j]=d.mulut,b=p.mulut||0;if(b>.12){const h=3+b*9,w=j==='lebar'?12:9;s.f(`M${f-w} ${y}Q${f} ${y+3} ${f+w} ${y}Q${f+w} ${y+h+3} ${f} ${y+h+3}Q${f-w} ${y+h+3} ${f-w} ${y}Z`,'#8E2238');s.f(E(f,y+h,w*.5,2.600),'#FF8E9B')}
 else if(em==='cemas')s.l(`M${f-7} ${y+5}Q${f} ${y-1} ${f+7} ${y+5}`,d.o,G-.8);else if(em==='kaget')s.f(E(f,y+4,4.500,5.500),'#8E2238');else if(j==='w')s.l(`M${f-10} ${y}Q${f-9} ${y+6} ${f-4} ${y+5}Q${f} ${y+4} ${f} ${y-1}Q${f} ${y+4} ${f+4} ${y+5}Q${f+9} ${y+6} ${f+10} ${y}`,d.o,G-.8)
 else{const w=j==='lebar'?16:8;s.l(`M${f-w} ${y}Q${f} ${y+w*.75+2} ${f+w} ${y}`,d.o,G-.5)}}
// kanvas
// Exporter hook: with p.u (loop phase 0..1) and p.lama (loop seconds) every motion does whole cycles, so loops close.
function gel(p,k){return p.u===undefined?p.t*k:6.283185307179586*p.u*Math.max(1,Math.round(k*p.lama/6.283185307179586))}
const C={},P2=d=>{if(d.length>900)return new Path2D(d);let v=C[d];if(!v){if(++n>4000){for(const k in C)delete C[k];n=0}v=C[d]=new Path2D(d)}return v};let n=0
function kanvas(c,L,tepi){c.lineCap=c.lineJoin='round';for(const o of L){if(o.k==='('){const g=o.g;c.save();c.translate((g.x||0)+(g.px||0),(g.y||0)+(g.py||0));if(g.r)c.rotate(g.r);c.scale(g.sx||1,g.sy||1);c.translate(-(g.px||0),-(g.py||0));continue}
 if(o.k===')'||o.k===']'){c.restore();continue}if(o.k==='['){c.save();if(!tepi)c.clip(P2(o.d));continue}
 if(tepi){if(o.k==='l'){c.strokeStyle='#FFFFFF';c.lineWidth=o.w+13;c.stroke(P2(o.d))}continue}
 const p=P2(o.d);if(o.a)c.globalAlpha=o.a;if(o.k==='l'){c.strokeStyle=o.c;c.lineWidth=o.w;c.stroke(p)}else if(o.k==='f'){c.fillStyle=o.c;c.fill(p)}
 else if(o.k==='c'){c.fillStyle=o.g;c.fill(p);c.save();c.clip(p);c.translate(-5,-7);c.fillStyle=o.c;c.fill(p);c.restore()}
 else{const b=o.box||[0,0,20,20],r=Math.max(b[2],b[3]),G=c.createRadialGradient(b[0]+b[2]*.36,b[1]+b[3]*.24,0,b[0]+b[2]*.44,b[1]+b[3]*.4,r*.78);G.addColorStop(0,o.tr);G.addColorStop(.42,o.c);G.addColorStop(1,o.g);c.fillStyle=o.box?G:o.c;c.fill(p)}c.globalAlpha=1}}
function gambar(c,id,gaya,p){const L=susun(id,gaya,p);if(gaya==='stiker')kanvas(c,L,true);kanvas(c,L)}
// keluaran SVG untuk Pairdraw
let u=0;function svg(id,gaya,p){const q=[],w=(L,t)=>{for(const o of L){if(o.k==='('){const g=o.g;q.push(`<g transform="translate(${(g.x||0)+(g.px||0)} ${(g.y||0)+(g.py||0)}) rotate(${(g.r||0)*57.2958}) scale(${g.sx||1} ${g.sy||1}) translate(${-(g.px||0)} ${-(g.py||0)})">`);continue}if(o.k===')'||o.k===']'){q.push('</g>');continue}if(o.k==='['){if(t){q.push('<g>');continue}u++;q.push(`<clipPath id="k${u}"><path d="${o.d}"/></clipPath><g clip-path="url(#k${u})">`);continue}
 if(t){if(o.k==='l')q.push(`<path d="${o.d}" fill="none" stroke="#FFFFFF" stroke-width="${o.w+13}" stroke-linecap="round" stroke-linejoin="round"/>`);continue}
 const a=o.a?` opacity="${o.a}"`:'';if(o.k==='l')q.push(`<path d="${o.d}" fill="none" stroke="${o.c}" stroke-width="${o.w}" stroke-linecap="round" stroke-linejoin="round"${a}/>`);else if(o.k==='c'){u++;q.push(`<path d="${o.d}" fill="${o.g}"/><clipPath id="k${u}"><path d="${o.d}"/></clipPath><g clip-path="url(#k${u})"><path d="${o.d}" transform="translate(-5 -7)" fill="${o.c}"/></g>`)}
 else if(o.k==='r'&&o.box){const b=o.box,R=Math.max(b[2],b[3])*.78;u++;q.push(`<radialGradient id="k${u}" gradientUnits="userSpaceOnUse" cx="${b[0]+b[2]*.42}" cy="${b[1]+b[3]*.34}" r="${R}"><stop offset="0" stop-color="${o.tr}"/><stop offset=".42" stop-color="${o.c}"/><stop offset="1" stop-color="${o.g}"/></radialGradient><path d="${o.d}" fill="url(#k${u})"/>`)}else q.push(`<path d="${o.d}" fill="${o.c}"${a}/>`)}}
 const L=susun(id,gaya,p);if(gaya==='stiker')w(L,true);w(L);return q.join('')}
const tambah=f=>{const b=f({E,K,mix,gel});for(const k in b)D[k]={toples:{x:21,y:-5,s:.7},tali:false,telinga:()=>{},belakang:()=>{},motif:()=>{},badan:()=>{},paket:1,...b[k]}}
return{D,gambar,susun,svg,P2,mix,tambah}})();if(typeof module!=='undefined')module.exports=Boneka
