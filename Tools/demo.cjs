const fs = require('node:fs'),{createCanvas}=require('@napi-rs/canvas')
const W=1200,H=590
function coast(c,peaks){
  let seed=34;
  const rnd=()=>((seed=Math.imul(1664525,seed)+1013904223>>>0)/4294967296);
  const table=Array.from({length:4096},rnd);
  function noise(x){const i=Math.floor(x),a=x-i;return (table[i&4095]*(1-a)+table[(i+1)&4095]*a)-.5}
  function f(x){return noise(x)+.53*noise(2.1*x)+.28*noise(4.4*x)+.14*noise(9.1*x)+.071*noise(19*x)+.04*noise(41*x)}
  function rect(x,y,w,h,col){c.fillStyle=col;c.fillRect(x,y,w,h)}
  function path(p,col){c.fillStyle=col;c.beginPath();c.moveTo(p[0],p[1]);for(let i=2;i<p.length;i+=2)c.lineTo(p[i],p[i+1]);c.closePath();c.fill()}
  function ellipse(x,y,rx,ry,col){c.beginPath();c.ellipse(x,y,rx,ry,0,0,Math.PI*2);c.fillStyle=col;c.fill()}
  function grad(y1,y2,colors){const g=c.createLinearGradient(0,y1,0,y2);colors.forEach((v,i)=>g.addColorStop(i/(colors.length-1),v));return g}
  const sea=355,sun=294;
  rect(0,0,W,sea,grad(0,sea,['#698eaa','#a2b7c3','#dcccbe','#f2d7ae']));
  const glow=c.createRadialGradient(sun,260,4,sun,260,466);
  glow.addColorStop(0,'#fff1cfff');glow.addColorStop(.22,'#ffd6a4ae');glow.addColorStop(1,'#ffe4ba00');rect(0,0,W,sea,glow);
  for(let i=0;i<150;i++){
    const x=rnd()*1450-180,y=45+rnd()*245,w=35+240*rnd(),sz=rnd()*17;
    const g=grad(y-sz,y+sz,['#e6dcdc00','#ffe6d51b','#ffeac400']);
    for(let j=0;j<w;j+=2){const dy=sz*(f((x+j)/49+i*13)*.45),h=Math.sin(j/w*Math.PI)*sz;
      rect(x+j,y+dy-h,2,2*h,g)}
  }
  ellipse(sun,260,25,25,'#fff9df');
  if(peaks){
    for(let j=0;j<2;j++){
      const g=grad(130,sea,j?['#576c83','#94a0ac','#ceb9ab']:['#8c94a1','#c0b1ac','#efcfb6']);
      let last=0;
      for(let x=0;x<W;x++){
        const d=Math.abs(x-(j?1000:654)),d2=Math.abs(x-(j?588:1100));
        const y=sea-28-Math.max(0,(j?132:183)-.45*d,114-.48*d2)-f(x/87+j*23)*72-f(x/13)*9;
        rect(x,y,1,sea-y,g);
        if(y<234+noise(x/23)*35&&y>last)rect(x,y,1,Math.min(40,4+12*(y-last)),'#fce8d680');
        last=y;
      }
    }
  }
  for(let n=0;n<3;n++){
    const land=['#969599','#7f8790','#586e79'][n];
    for(let x=0;x<W;x++){
      const h=Math.max(0,1-Math.abs(x-[85,1150,950][n])/[340,747,350][n]);
      const y=sea-h*(52+48*f(x/130+n*120)+6*f(x/17));
      if(h>0)rect(x,y,1,sea-y+.4,land);
    }
  }
  rect(0,sea,W,H-sea,grad(sea,H,['#b3b0a5','#88a2ad','#507f95','#345468']));
  for(let y=sea;y<H;y++){
    const z=(y-sea)/(H-sea),w=3+z*13;
    for(let x=-30;x<W;x+=rnd()*w+2){
      const v=rnd(),near=Math.abs((x-sun)/(45+180*z));
      c.globalAlpha=v*(.13+.3*z);
      rect(x,y,rnd()*w*2,1+rnd()*z*2,noise(x/(16+z*63)+y*9.6)+v*.32>.22?'#eff2f0':'#1a3a50');
      c.globalAlpha=Math.min(1,Math.exp(-near*near*1.6))*(.36+.45*rnd());
      rect(x,y,rnd()*w*2,1+z,'#ffd0a3');
    }
    c.globalAlpha=.95-z*.3;
    for(let i=0;i<7;i++)rect(sun+(rnd()-rnd())*(28+z*113),y,rnd()*(1+z*15)+1,.45+z*.5,'#fff1c6');
  }
  c.globalAlpha=1;
  function bird(x,y,k){c.save();c.translate(x,y);c.scale(k,k);path([-16,-4,-7,-4,0,0,7,-5,15,-6,8,-3,0,3,-7,-2],'#3d464b');c.restore()}
  bird(481,156,.82);bird(528,143,.55);bird(505,180,.41);
  const cliff=x=>Math.min(600,357+(940-x)*.22+Math.max(0,760-x)*.32-22*f(x/52)-6*f(x/9));
  for(let x=420;x<W;x++){
    const top=cliff(x);rect(x,top,1,H-top,grad(335,590,['#706458','#384249','#28333a']));
  }
  for(let j=0;j<3200;j++){
    const x=447+rnd()*800,y=cliff(x)+rnd()*250;
    if(y>H)continue;
    const w=4+Math.pow(rnd(),2)*47;
    path([x,y,x+w*.62,y-w*.15,x+w,y+w*.6,x+w*.7,y+w,x-w*.23,y+w*.44],['#4c4b45','#343e43','#23343b','#5b554a','#2c363b'][j%5]);
    path([x,y,x+w*.62,y-w*.15,x+w*.14,y+w*.22,x-w*.23,y+w*.44],['#947863','#756458','#4f514b','#836f58'][j%4]);
  }
  for(let x=710;x<W;x++){
    let a=cliff(x)-9+f(x/70)*15;
    let thick=(9+55*(x-710)/490)+8*f(x/76);
    rect(x,a,1,thick,'#66664c');rect(x,a,1,thick*rnd()*.7,'#98825d');
  }
  function cottage(x,y,k){
    c.save();c.translate(x,y);c.scale(k,k);
    rect(0,-42,88,42,'#bcbcb4');path([-35,0,-35,-43,0,-64,24,-42,24,0],'#fcf0d9');
    path([-8,-65,70,-65,102,-40,20,-40],'#884436');path([-43,-42,-8,-66,-3,-62,-38,-40],'#af6245');
    rect(-17,-28,13,28,'#504b42');for(let i=0;i<3;i++)rect(32+i*19,-31,9,14,'#3b4750');
    rect(50,-80,10,19,'#dbcdb7');c.restore()
  }
  cottage(933,350,.87);cottage(1040,328,.61);
  c.save();c.translate(812,0);
  let walls=c.createLinearGradient(-36,0,36,0);
  ['#f8e5cb','#fff8e2','#f4ebd8','#b6b7b1','#89959a','#74818b'].forEach((a,i)=>walls.addColorStop(i/5,a));
  path([-40,385,-22,185,22,185,40,385],walls);
  path([-30,275,-25,227,25,227,30,275],'#ae4938');path([2,275,2,227,25,227,30,275],'#853b35');
  rect(-26,182,52,10,'#444b4b');rect(-33,176,66,7,'#323a41');
  for(let i=-4;i<=4;i++)rect(i*8-1,159,1.7,19,'#2a373a');
  rect(-33,159,66,2,'#394544');
  rect(-18,130,36,46,'#37444a');rect(-15,137,30,21,'#fcc76b');rect(-13,137,11,21,'#fff6bf');rect(-1,136,2,23,'#4f4e44');
  path([-25,135,-15,121,0,114,15,121,25,135],'#9d3d2f');path([-1,114,15,121,25,135,9,135],'#632d2a');rect(-1,95,2,24,'#303437');ellipse(0,112,3,3,'#303437');
  for(const y of [203,242,292,333]){rect(-9,y,9,14,'#4a5151');rect(-8,y,2,14,'#dccbb5')}
  rect(10,351,16,36,'#394548');rect(-43,381,86,8,'#515859');c.restore();
  for(let i=0;i<7500;i++){
    const x=709+rnd()*500,y=cliff(x)-6+f(x/70)*15+rnd()*Math.max(12,80*(x-705)/490);
    if(y<385&&Math.abs(x-812)<43)continue;
    rect(x,y,(rnd()*2+.4),rnd()*8+1,['#c29863','#696448','#948158','#4e533f','#af9565'][i%5])
  }
  const all=c.getImageData(0,0,W,H),px=all.data;
  for(let j=0;j<px.length;j+=4){
    const a=(rnd()+rnd()-1)*8;
    px[j]+=a;px[j+1]+=a;px[j+2]+=a;
  }
  c.putImageData(all,0,0);return px;
}
for(const peaks of [false,true]){
 const c=createCanvas(W,H);coast(c.getContext('2d'),peaks)
 fs.writeFileSync(__dirname+'/../Resources/'+(peaks?'peak':'coast')+'.png', c.toBuffer('image/png'))
}
