// Rangka yang sama digambar ke kotak kecil 80x76, lalu tiap pixel diambil warna terbanyaknya. Garis tepi 1 pixel dihitung dari batas antar bagian; muka dicap pixel demi pixel.
const Pixel=(()=>{const W=80,H=78,SS=3,K=.28,X0=40,Y0=74,{susun,P2,mix,D}=Boneka
const buat=()=>{const c=document.createElement('canvas');c.width=W*SS;c.height=H*SS;return c.getContext('2d',{willReadFrequently:true})},A=buat(),B=buat()
const kode=i=>`rgb(${i*7%256},${i*35%256},${i})`
function lukis(L){let n=0,muka,caps=[];for(const c of[A,B]){c.setTransform(1,0,0,1,0,0);c.clearRect(0,0,W*SS,H*SS);c.setTransform(SS*K,0,0,SS*K,X0*SS,Y0*SS);c.lineCap=c.lineJoin='round'}
 for(const o of L){if(o.k==='('){const g=o.g;for(const c of[A,B]){c.save();c.translate((g.x||0)+(g.px||0),(g.y||0)+(g.py||0));if(g.r)c.rotate(g.r);c.scale(g.sx||1,g.sy||1);c.translate(-(g.px||0),-(g.py||0))}continue}
  if(o.k===')'){A.restore();B.restore();continue}if(o.k==='['){A.save();A.clip(P2(o.d));continue}if(o.k===']'){A.restore();continue}
  if(o.k==='muka'){const T=A.getTransform(),q=(x,y)=>{const p=T.transformPoint(new DOMPoint(x,y));return[Math.round(p.x/SS),Math.round(p.y/SS)]};muka={o,ki:q(-o.d.mt[0]+o.f,o.d.mt[1]),ka:q(o.d.mt[0]+o.f,o.d.mt[1]),mu:q(o.f,o.d.mulut[0])};continue}
  if(o.k==='cap'){const q=A.getTransform().transformPoint(new DOMPoint(o.x,o.y));caps.push({o,n,x:Math.round(q.x/SS-o.rows[0].length/2),y:Math.round(q.y/SS-o.rows.length/2)});continue}
  const p=P2(o.d);if(o.id===1)n++;if(o.k==='l'){A.strokeStyle=o.c;A.lineWidth=o.w;A.stroke(p);if(o.id){B.strokeStyle=kode(n);B.lineWidth=o.w;B.stroke(p)}continue}
  if(o.k==='c'){A.fillStyle=o.g;A.fill(p);A.save();A.clip(p);A.translate(-5,-7);A.fillStyle=o.c;A.fill(p);A.restore();if(o.id){B.fillStyle=kode(n);B.fill(p)}}else{A.fillStyle=o.c;A.fill(p)}}return{muka,caps}}
const EY={biasa:['.KKK.','KWWIK','KWIIK','KIIIK','KILLK','.KKK.'],lash:['KKKKK','KWWIK','KWIIK','KIIIK','KILLK','.KKK.'],sayu:['KKKKK','KWIIK','KIILK','.KKK.'],fokus:['KKKKK','KWIIK','KIILK','.KKK.'],kaget:['.KKKKK.','KWWIIIK','KWWIIIK','KIIIIIK','KIIIILK','KIIILLK','.KKKKK.'],senang:['.KKK.','K...K','K...K'],tidur:['K...K','.KKK.'],kedip:['KKKKK']}
const MU={w:['K..K..K','.KK.KK.'],u:['K..K','.KK.'],lebar:['K.....K','.KKKKK.'],paruh:['.OOO.','OOOOO','.QQQ.'],buka:['KKKKK','KRRRK','.KPK.'],lebarbuka:['KKKKKKK','KRRRRRK','.KPPPK.'],paruhbuka:['.OOO.','OOOOO','.RRR.','.QQQ.'],cemas:['.KK.','K..K'],kaget:['KKK','KRK','KKK']}
function warna(id,p){const L=susun(id,'pixel',p),mk=lukis(L),a=new Uint32Array(A.getImageData(0,0,W*SS,H*SS).data.buffer),b=new Uint32Array(B.getImageData(0,0,W*SS,H*SS).data.buffer),out=new Uint32Array(W*H),idn=new Uint8Array(W*H)
 const sah=v=>{const i=v>>>16&255;return(v>>>24)>200&&(v&255)===i*7%256&&(v>>>8&255)===i*35%256?i:0}
 for(let y=0;y<H;y++)for(let x=0;x<W;x++){let pen=0,bw=0,bn=0;const c={},d={};for(let j=0;j<SS;j++)for(let i=0;i<SS;i++){const q=(y*SS+j)*W*SS+x*SS+i,v=a[q];if(v>>>24>127){pen++;const u=(v|0xff000000)>>>0;c[u]=(c[u]||0)+(i===1&&j===1?1.5:1)}const s=sah(b[q]);if(s)d[s]=(d[s]||0)+1}if(pen*2>SS*SS){for(const u in c)if(c[u]>bn){bn=c[u];bw=+u}out[y*W+x]=bw>>>0;let m=0;for(const u in d)if(d[u]>m){m=d[u];idn[y*W+x]=+u}}}
 const h2=h=>(0xff000000|parseInt(h.slice(5,7),16)<<16|parseInt(h.slice(3,5),16)<<8|parseInt(h.slice(1,3),16))>>>0,O=h2(D[id].o),hs=out.slice()
 for(let y=0;y<H;y++)for(let x=0;x<W;x++){const q=y*W+x,t=[x?q-1:q,x<W-1?q+1:q,y?q-W:q,y<H-1?q+W:q];if(!out[q]){if(t.some(k=>out[k]))hs[q]=O}else if(idn[q]&&t.some(k=>idn[k]>idn[q]))hs[q]=O}
 for(const{o,n,x,y}of mk.caps)o.rows.forEach((r,j)=>[...r].forEach((k,i)=>{const X=x+i,Y=y+j,q=Y*W+X;if(k!=='.'&&X>=0&&Y>=0&&X<W&&Y<H&&idn[q]===n&&o.warna[k])hs[q]=h2(o.warna[k])}))
 if(mk.muka)muka(hs,mk.muka,h2,id);return hs}
function muka(hs,{o,ki,ka,mu},h2,id){const{d,em,p}=o,C={K:h2(d.o),W:h2('#FFFFFF'),I:h2(d.iris),L:h2(mix(d.iris,'#FFFFFF',.5)),R:h2('#B3324B'),P:h2('#FF8E9B'),O:h2('#FFA02E'),Q:h2('#D9731F'),H:h2(d.hd||'#E8604F')};for(const k in d.warna||{})C[k]=h2(d.warna[k])
 const titik=(x,y,w)=>{if(x>=0&&y>=0&&x<W&&y<H)hs[y*W+x]=w},cap=(P,x,y,bal,ganti)=>P.forEach((r,j)=>[...r].forEach((k,i)=>{if(k!=='.')titik(x+(bal?r.length-1-i:i),y+j,ganti||C[k])}))
 const E=em==='tidur'?'tidur':em==='senang'?'senang':p.kedip?'kedip':em==='kaget'?'kaget':em==='fokus'?'fokus':d.sayu?'sayu':d.ket==='Anime'?'lash':'biasa',P=d.mataku?.[E]||d.mataku?.semua||EY[E],garis=['tidur','senang','kedip'].includes(E)&&d.mataPutih?C.W:0,l=E==='biasa'||E==='lash'||E==='sayu'?Math.round((p.lirik?.[0]||0)*1.2):0
 for(const[q,[x,y]]of[[-1,ki],[1,ka]]){if(!P.length)continue;const X=x-Math.floor(P[0].length/2)+l,Y=y-Math.floor(P.length/2)+(E==='kedip'||E==='tidur'?1:0);cap(P,X,Y,!!d.mataCermin&&q>0,garis);if(d.mataPutih&&!garis&&E!=='kaget'){for(const[i,k]of[[1,1],[2,1],[1,2]])titik(X+i,Y+k,C.W)}
  if(em==='cemas'&&!d.tanpaAlis)for(let i=0;i<4;i++)titik(x-2+i,y-4-(q<0?+(i>1):+(i<2)),C.K);}
 const j=d.mulut[1],bk=(p.mulut||0)>.42;let M=j==='paruh'?(bk||em==='kaget'?MU.paruhbuka:MU.paruh):bk?(j==='lebar'?MU.lebarbuka:MU.buka):em==='kaget'?MU.kaget:em==='cemas'?MU.cemas:MU[j];if(d.mulutku)M=d.mulutku[bk?'buka':em==='kaget'?'kaget':em==='cemas'?'cemas':em==='senang'?'senang':'biasa']||d.mulutku.biasa;if(M.length)cap(M,mu[0]-Math.floor(M[0].length/2),mu[1]);if(j==='w'){cap(['HHH','.H.'],mu[0]-1,mu[1]-2)}}
const kn=document.createElement('canvas');kn.width=W;kn.height=H;const kc=kn.getContext('2d')
function bingkai(id,p,cv){const c=cv?cv.getContext('2d'):kc,hs=warna(id,p);c.putImageData(new ImageData(new Uint8ClampedArray(hs.buffer),W,H),0,0);return cv||kn}
function lapis(id,p){const hs=warna(id,p),g={};for(let y=0;y<H;y++)for(let x=0;x<W;){const v=hs[y*W+x];let n=1;while(x+n<W&&hs[y*W+x+n]===v)n++;if(v)(g[v]??=[]).push([x,y,n]);x+=n}return Object.entries(g).map(([v,q])=>['#'+[v&255,v>>>8&255,v>>>16&255].map(k=>k.toString(16).padStart(2,'0')).join(''),q])}
return{W,H,X0,Y0,K,kanvas:kn,bingkai,lapis}})()
