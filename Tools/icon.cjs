const fs=require('fs'), {createCanvas}=require('@napi-rs/canvas')
const dir=__dirname+'/../build/Guangyu.iconset'
fs.mkdirSync(dir,{recursive:true})
for(const size of [16,32,128,256,512])for(const factor of [1,2]){
 const n=size*factor,canvas=createCanvas(n,n),c=canvas.getContext('2d')
 c.scale(n/1024,n/1024)
 function round(x,y,w,r){c.beginPath();c.roundRect(x,y,w,w,r);c.closePath()}
 function grad(y1,y2,colors){let g=c.createLinearGradient(0,y1,0,y2); colors.forEach((col,i)=>g.addColorStop(i/(colors.length-1),col));return g}
 round(88,88,848,190);c.fillStyle=grad(90,920,['#40525f','#171d27']);c.shadowBlur=n*.035;c.shadowOffsetY=n*.016;c.shadowColor='#0007';c.fill()
 c.shadowColor='transparent';c.strokeStyle='#ffffff30';c.lineWidth=5;c.stroke()
 c.save()
 c.beginPath();c.arc(512,512,323,0,Math.PI*2);c.clip()
 c.fillStyle=grad(190,800,['#54b0b2','#e4ffc9','#ffbe87']);c.fillRect(0,0,1024,1024)
 c.fillStyle='#fff9d4';c.beginPath();c.arc(428,441,104,0,Math.PI*2);c.fill()
 function path(points,color){c.fillStyle=color;c.beginPath();for(const [x,y] of points)c.lineTo(x,y);c.closePath();c.fill()}
 path([[140,552],[260,490],[398,580],[584,531],[743,419],[910,476],[892,895],[153,911]],'#509193')
 path([[137,600],[337,529],[542,644],[802,590],[909,701],[815,915],[137,876]],'#173c4b')
 path([[118,687],[598,568],[674,498],[845,432],[980,736],[690,933],[324,910]],'#265b64')
 path([[176,747],[480,663],[728,693],[903,760],[606,897],[319,850]],'#102b38')
 c.restore()
 c.strokeStyle='#c6faf2';c.lineWidth=14;c.beginPath();c.arc(512,512,325,0,Math.PI*2);c.stroke()
 c.strokeStyle='#eafffa';c.lineWidth=16;c.lineCap='round';c.beginPath();c.moveTo(511,153);c.lineTo(511,871);c.stroke()
 c.fillStyle='#effffc';c.beginPath();c.arc(511,583,55,0,Math.PI*2);c.fill()
 fs.writeFileSync(dir+'/icon_'+size+'x'+size+(factor>1?'@2x':'')+'.png',canvas.toBuffer('image/png'))
}
