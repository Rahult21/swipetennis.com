const fs=require('fs')
const inputs=[374,375].map(n=>JSON.parse(fs.readFileSync('comparison/'+n+'.json')))
const groups=['Gesture','Replay','Net','Contact','Live','Lobby','Select']
const notes=['Free hand  /  2 s → 1 s','Ball path  /  3 s → 2 s','Approach to the net','Forehand contact','Live camera','Lobby · racket taps','Avatar Select · front']
let panels=[],labels=[],samples=[]
for(let i=0;i<groups.length;i++){
  const pair=inputs.map(a=>a.filter(v=>v.key===groups[i]))
  if(pair.some(v=>v.length!==(i<3?49:1)))throw Error(groups[i])
  samples.push(pair)
  console.log(groups[i],pair.map(v=>v[0].distance.toFixed(2)+'m'),pair.map(v=>v.length))
}
for (let i of [4,5,6]) if (JSON.stringify(samples[i][0])!==JSON.stringify(samples[i][1])) throw Error("control changed "+i)
let html='<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>SwipeTennis · 375</title><style>body{max-width:1080px;margin:auto;padding:3%;background:#071d23;color:#eff6ed;font-family:system-ui}h1{font-size:clamp(28px,4vw,52px);letter-spacing:-.05em;margin:.3em 0}b{color:#c0f570}p{color:#bdd2d5;line-height:1.4}main{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(290px,100%),1fr));gap:18px}article,aside{background:#113039;padding:14px;border-radius:15px}h3{margin:0 0 8px}svg{width:100%;border-radius:8px}button{border:0;padding:10px 18px;border-radius:18px;background:#c0f570;color:#071d23;font-size:16px}input{width:65%;margin:20px;accent-color:#c0f570}section{display:flex;align-items:center;position:sticky;top:0;background:#071d23;padding:6px 0;z-index:1}</style><body><b>SWIPETENNIS &nbsp; / &nbsp; 374 → 375</b><h1>Match highlights</h1><p>Offline pose and camera projections from the game engine. These diagrams omit skin, clothing, lighting and spectators. They are not game screenshots. Both columns start together. The shorter clip holds its last frame so you can compare the endings.</p><section><button id="play">Play</button><input aria-label="Time" type="range" min="0" max="5" value="0" step=".01" id="slider"><span id="time"></span></section><main>'
for(let i=0;i<groups.length;i++)html+='<article><h3>'+notes[i]+'</h3><svg id="panel'+i+'" viewBox="0 0 510 548"></svg></article>'
html+='<aside><b>What to check</b><p>The feet stay planted as the hand rises. The replay opens just before contact. Only the closing step remains before the greetings.</p><p>The net panel shows the approach and first 1.1 seconds at the net. The live forehand, lobby and avatar poses are unchanged controls. The contact panel isolates lens distance.</p><p>Distances measure eye to target. The dots mark recorded joints. The yellow circle shows the ball.</p></aside></main>'
function show(data){
 const slider=document.getElementById('slider'), btn=document.getElementById('play')
 let running=false,last
 function body(p,color) {
  let s=''
  function path(a,w,c=color){s+='<polyline points="'+a.map(k=>p[k].join(',')).join(' ')+'" fill="none" stroke="'+c+'" stroke-width="'+w+'" stroke-linecap="round" stroke-linejoin="round"/>'}
  function dot(q,r,c){s+='<circle cx="'+q[0]+'" cy="'+q[1]+'" r="'+r+'" fill="'+c+'"/>'}
  path([0,2,4,5,3,1],6);path([4,6,7,5],6);path([10,8,6],5);path([7,9,11],5);path([11,13,14],3,'#95bec6')
  for(let i=0;i<12;i++)dot(p[i],2.5,'#fbf7ec')
  let r=Math.max(3,Math.min(23,Math.hypot(p[6][0]-p[7][0],p[6][1]-p[7][1])*.31))
  dot(p[12],r,color)
  return s
 }
 function draw(){
  let t=+slider.value
  document.getElementById('time').textContent=t.toFixed(2)+' s'
  data.forEach((pair,i)=>{
   let svg=''
   for(let j=0;j<2;j++){
    let duration=[[2,1],[3,2],[5,1.62]][i]?.[j]||1
    let stream=pair[j],frame=stream[Math.round((stream.length-1)*Math.min(1,t/duration))]
    let c=j?'#bcf979':'#87c5f5'
    svg+='<g transform="translate('+(j*260)+' 0)"><rect width="250" height="548" fill="#09252b"/><text x="12" y="30" font-family="system-ui" font-size="19" fill="'+c+'">'+(j?'375':'374')+' · '+frame.distance.toFixed(1)+' m</text><svg y="48" width="250" height="500" viewBox="0 0 250 500" overflow="hidden">'
    for(let h=50;h<500;h+=50)svg+='<path stroke="#19373d" d="M0 '+h+'h250"/>'
    if(frame.b)svg+=body(frame.b,'#faad79')
    svg+=body(frame.a,c)
    if(frame.ball)svg+='<circle cx="'+frame.ball[0]+'" cy="'+frame.ball[1]+'" r="6" fill="#ffdf49"/>'
    svg+='</svg></g>'
   }
   document.getElementById('panel'+i).innerHTML=svg
  })
 }
 function tick(stamp){if(!running)return;slider.value=(+slider.value+(stamp-last)/1000)%5;last=stamp;draw();requestAnimationFrame(tick)}
 btn.onclick=()=>{running=!running;btn.textContent=running?'Pause':'Play';if(running){last=performance.now();requestAnimationFrame(tick)}}
 slider.oninput=()=>{running=false;btn.textContent='Play';draw()};slider.value=.7;draw()
}
fs.writeFileSync('comparison/Highlights.html',html+'<script>('+show.toString()+')('+JSON.stringify(samples)+')</script></body></html>')
