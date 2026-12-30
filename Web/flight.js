// The live editor stays on the sheet while its top corners fold in.
// The reverse side and the four wing panels are projected onto the canvas.
import { $, post } from './ui.js'
const root = document.documentElement
const sheet = $('#sheet')
const canvas = $('#handle')
const ctx = canvas.getContext('2d')
const mix = (a,b,t) => a+(b-a)*t
const blend = (a,b,t) => a.map((v,i)=>mix(v,b[i],t))
const clamp = v=>Math.max(0,Math.min(1,v))
const ease = (a,b,t) => {
  const x = clamp((t-a)/(b-a))
  return x*x*(3-2*x)
}
const {sin,cos,PI} = Math
const lean = 54*PI/180
const outline = '#825624'
const wing = ['#ffe28a','#fff1bd','#f0a627','#ffcf54']
// The native hover target uses the same outline as the final canvas frame,
// in points relative to the centre of the right-hand handle.
const parkedSpan=32, rim=2
const wingStroke=span=>Math.max(1.45,span*.024)
const profile=[[154,9],[91,24],[106,33],[105,47],[113,36],[130,56]].map(([x,y])=>[x-122,y-32])
export const parkedPlane={
  points:profile.map(([x,y])=>[x*parkedSpan/63,y*parkedSpan/63]),
  stroke:wingStroke(parkedSpan)+rim
}
const plane = profile.map(([x,y])=>[
  x*cos(lean)+y*sin(lean), -x*sin(lean)+y*cos(lean)
])

// Rotate p around the crease from a to b, then apply a perspective divide.
function hinge(p,a,b,f,depth) {
  const dx=b[0]-a[0],dy=b[1]-a[1]
  const u=((p[0]-a[0])*dx+(p[1]-a[1])*dy)/(dx*dx+dy*dy)
  const x=a[0]+u*dx,y=a[1]+u*dy
  const theta=f*PI
  const z=Math.hypot(p[0]-x,p[1]-y)*sin(theta)
  const q=depth/(depth-z)
  return [(x+(p[0]-x)*cos(theta))*q,(y+(p[1]-y)*cos(theta))*q]
}
function polygon(points,fill,border,width=1) {
  ctx.beginPath()
  points.forEach(([x,y],i)=>i ? ctx.lineTo(x,y) : ctx.moveTo(x,y))
  ctx.closePath()
  ctx.fillStyle=fill
  ctx.fill()
  if (border && width>0) {
    ctx.strokeStyle=border
    ctx.lineJoin='round'
    ctx.lineWidth=width
    ctx.stroke()
  }
}
function flap(points,light,shade,alpha,strokeWidth) {
  ctx.save()
  ctx.globalAlpha=alpha
  const grad=ctx.createLinearGradient(...points[1],...points[2])
  grad.addColorStop(0,light)
  grad.addColorStop(1,shade)
  ctx.shadowColor='rgba(83,48,9,.22)'
  ctx.shadowBlur=strokeWidth*4
  ctx.shadowOffsetY=strokeWidth*1.5
  polygon(points,grad,'#99632188',strokeWidth)
  ctx.restore()
}

let raf=0, progress=0, target=0
let W,H,dpr,direction,paper,light,tab
let angleOffset=0
function setupScene() {
  W=innerWidth; H=innerHeight
  tab=Math.min(42,W)
  dpr=window.devicePixelRatio || 1
  direction=root.dataset.edge==='left' ? -1 : 1
  const css=getComputedStyle(root)
  paper='rgb('+css.getPropertyValue('--paper')+')'
  light=css.getPropertyValue('--pop').trim()
  if(canvas.width!==Math.round(W*dpr) || canvas.height!==Math.round(H*dpr)) {
    canvas.width=Math.round(W*dpr)
    canvas.height=Math.round(H*dpr)
  }
  ctx.setTransform(dpr,0,0,dpr,0,0)
}
function trail(t,at) {
  const back=angleOffset < -.015
  const fade=ease(.49,.65,t)*(1-ease(.84,.995,t))
  if(fade<=0) return
  ctx.save()
  ctx.globalAlpha=fade
  ctx.lineCap='round'
  ctx.lineWidth=1.8
  ctx.strokeStyle='#c28b35'
  ctx.setLineDash([4,6])
  ctx.beginPath()
  for(let i=0;i<=40;i++){
    const s=clamp(t+(back?1:-1)*(1-i/40)*.26)
    const [x,y]=at(s)
    if (i===0) ctx.moveTo(x,y)
    else ctx.lineTo(x,y)
  }
  ctx.stroke()
  ctx.setLineDash([])
  for(let i=0;i<3;i++){
    const [x,y]=at((back ? .68 : .54)+i*.075)
    const radius=Math.max(0,sin(PI*clamp((t-.48-i*.06)*3.4)))*(i===1?4:6)
    const cy=y+[23,-21,18][i]
    const spark=Array.from({length:8},(_,k)=>{
      const r=k%2?radius*.29:radius
      return [x+r*cos(k*PI/4),cy+r*sin(k*PI/4)*1.2]
    })
    polygon(spark,'#ffda66','#b77626',.6)
  }
  ctx.restore()
}

function drawFold(t) {
  const D=direction
  const corner = ease(.005,.265,t)
  const tuck = ease(.16,.435,t)
  const wings = ease(.305,.575,t)
  const paperTint = ease(.17,.30,t)
  const travel = ease(.48,1,t)
  const tilting = ease(.18,.59,t)
  const angle = D*(lean*tilting + .31*sin(PI*travel) + angleOffset)
  const tiltFit = W/(W*Math.abs(cos(angle))+H*Math.abs(sin(angle)))
  const heightFit = H/(H*Math.abs(cos(angle))+W*Math.abs(sin(angle)))
  const scale = Math.min(tiltFit,heightFit,mix(1,Math.min(180,W*.42)/W,ease(0,.49,t)))
  const span = mix(Math.min(143,W*.34),parkedSpan,ease(.49,.985,t))
  const center = s=>{
    const f=ease(.48,1,s)
    const takeoff=ease(0,.48,s)
    const x=W/2 + D*mix(-W*.105*takeoff*ease(.16,.48,s),W/2-tab/2,f)
    const y=H/2+Math.min(38,H*.078)*takeoff*(1-f)-Math.min(51,H*.105)*sin(f*PI)
    return [x,y]
  }
  const [cx,cy]=center(t)
  const hw=W/2,hh=H/2
  const f=Math.min(hw,H*.59)
  const nose=[0,-hh]
  const body=[nose,[-hw,hh],[-.135*W,hh],[0,hh],[.135*W,hh],[hw,hh]]
  const a=hinge([-hw,-hh],nose,[-hw,-hh+f],corner,W*2.7)
  const b=hinge([hw,-hh],nose,[hw,-hh+f],corner,W*2.7)
  const points=body.map((p,i)=>{
    const end=[D*plane[i][0]*span/63,plane[i][1]*span/63]
    const start=[D*p[0]*scale,p[1]*scale]
    const k=i===3 ? ease(.29,.505,t) : wings
    const point=blend(start,end,k)
    // Mountain fold at the keel, valley folds at the wing roots.
    if (i===2||i===4) point[1]-=sin(PI*k)*span*.128
    if (i===3) point[1]+=sin(PI*k)*span*.074
    return point
  })
  const width=mix(.85,wingStroke(span),wings)
  // Hand off the live sheet only after the folded face is fully opaque.
  // A cross-fade here would show the desktop through both paper layers.
  const live = t < .225
  sheet.style.visibility=live?'visible':'hidden'
  if(live) {
    const p=[nose,b,[hw,-hh+f],[hw,hh],[-hw,hh],[-hw,-hh+f],a]
    if(corner>=.5) {p.splice(6,1);p.splice(1,1)}
    sheet.style.clipPath='polygon('+p.map(([x,y])=>(x+hw)+'px '+(y+hh)+'px').join(',')+')'
    sheet.style.transform='translate3d('+(cx-hw)+'px,'+(cy-hh)+'px,0) rotate('+angle+'rad) scale('+scale+')'
  }
  ctx.clearRect(0,0,W,H)
  trail(t,center)
  ctx.save()
  ctx.translate(cx,cy)
  ctx.rotate(angle)
  // First fold the two top corners, then tuck the long edges under the wings.
  if (wings<1) {
    ctx.save()
    ctx.scale(scale,scale)
    if(corner>=.5 && paperTint<1) {
      const shoulder=hinge([hw,-hh+f],nose,[hw,hh],tuck,W*3)
      const cut=[nose,shoulder,[hw,hh],[-hw,hh],[-shoulder[0],shoulder[1]]]
      ctx.globalAlpha=ease(.135,.22,t)
      polygon(cut,paper,'#ae802c70',width/scale)
      ctx.globalAlpha=1
    }
    for(const sign of [-1,1]) {
      const base=[sign*hw,hh]
      const shoulder=[sign*hw,-hh+f]
      const top=sign===1?b:a
      if(corner>0 && tuck<1){
        const fold=hinge(shoulder,nose,base,tuck,W*3)
        const tip=hinge(top,nose,base,tuck,W*3)
        const strength=ease(.01,.14,t)*(1-ease(.29,.396,t))
        flap([nose,fold,tip],corner<.5?light:'#fff5c9',corner<.5?paper:'#eeba56',strength,width/scale)
        if (tuck>0) flap([nose,base,fold],'#ffe48f','#d89931',strength*ease(.16,.24,t),width/scale)
      }
    }
    ctx.restore()
  }
  if(paperTint>0) {
    const [n,l,m,k,r,last]=points
    ctx.globalAlpha=paperTint
    ctx.save()
    ctx.shadowBlur=mix(10,3,travel)
    ctx.shadowColor='rgba(68,39,2,.33)'
    ctx.shadowOffsetY=mix(6,1,travel)
    polygon([n,l,m,k,r,last],'#ffca4b',t>.82?'#fff8dc':outline,width+rim*ease(.82,.98,t))
    ctx.restore()
    for (const i of [1,2,0,3]) {
      polygon([n,points[i+1],points[i+2]],wing[i],outline,width)
    }
    if (wings>.55) {
      const mid=blend(r,last,.15)
      polygon([blend(mid,n,.08),blend(r,n,.8),blend(blend(r,last,.29),n,.36)],'#fff1b7')
    }
    ctx.globalAlpha=1
  }
  ctx.restore()
}
function paint(t,fold) {
  if (fold) { drawFold(t);return }
  const k=ease(0,1,t)
  drawFold(1)
  sheet.style.visibility='visible'
  sheet.style.clipPath='none'
  sheet.style.transform='translate3d('+(direction*W*k)+'px,0,0)'
  canvas.style.opacity=ease(.42,1,t)
}

export function settle(hidden) {
  cancelAnimationFrame(raf)
  raf=0
  progress=target=hidden?1:0
  angleOffset=0
  root.classList.remove('moving')
  root.classList.toggle('compact',hidden)
  sheet.removeAttribute('style')
  canvas.style.opacity=''
  if (hidden) { setupScene(); drawFold(1); sheet.removeAttribute('style') }
  else {canvas.width=canvas.height=1}
}
export function move({hide,fold,token,duration}) {
  cancelAnimationFrame(raf)
  setupScene()
  target=hide?1:0
  const start=performance.now()
  const from=progress
  const originalAngle=angleOffset
  root.classList.add('moving')
  root.classList.remove('compact')
  canvas.style.opacity=''
  function step(now) {
    const delta=Math.max(0,(now-start)/duration)
    progress=clamp(from+(hide?delta:-delta))
    // Bank away from the dock on the return flight. Preserve orientation if
    // the pointer reverses the motion before the plane reaches the edge.
    const bank=hide?0:-2.38*ease(.46,.68,progress)*(1-ease(.81,1,progress))
    angleOffset=mix(originalAngle,bank,ease(0,.115,delta))
    if (progress===target) {
      settle(hide)
      post('landed',{token})
      return
    }
    paint(progress,fold)
    raf=requestAnimationFrame(step)
  }
  step(start)
}
export function sample(t,fold=true,opening=false) {
  setupScene()
  angleOffset=opening?-2.38*ease(.46,.68,t)*(1-ease(.81,1,t)):0
  root.classList.add('moving')
  root.classList.remove('compact')
  paint(t,fold)
}
