"""Original SVG drawings. Each file is independently viewable and animates offline.
Coordinates are in one 360x250 viewBox; native rendering consumes the same paths.
"""
import argparse, json, math, xml.etree.ElementTree as ET
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output',type=Path,default=ROOT/'ios/Boji/ExerciseVectors')
parser.add_argument('--only',nargs='*',help='Regenerate selected assets while retaining unrelated files')
args=parser.parse_args()
OUT=args.output;OUT.mkdir(parents=True,exist_ok=True)
CAT=json.loads((ROOT/'shared/exercises.json').read_text())
INK='#243C32';SKIN='#D9BFA5';GREEN='#427C58';LIME='#BCD984';MACHINE='#96ADA3';PALE='#E1E9E3';GHOST='#B8C8BD'
# Role colours: the App maps these to the Iron & Chalk palette; they also read correctly as a standalone SVG.
LOAD='#C6E83A';M1='#E4572E';M2='#F0A07E';M1F='#9E3F24';M2F='#A87560'
MUSCLE_NAMES={'chest':'胸大肌','upperChest':'上胸','frontDelt':'三角肌前束','sideDelt':'三角肌中束','rearDelt':'三角肌后束','triceps':'肱三头肌',
 'biceps':'肱二头肌','forearm':'前臂','lats':'背阔肌','upperBack':'斜方肌与菱形肌','lowerBack':'下背','abs':'腹肌','glutes':'臀大肌',
 'quads':'股四头肌','hamstrings':'腘绳肌','calves':'小腿','abductors':'臀中肌'}
MOVEMENT_MUSCLES={'平推':(['chest'],['frontDelt','triceps']),'上斜推举':(['upperChest'],['frontDelt','triceps']),'夹胸':(['chest'],['frontDelt']),
 '垂直拉':(['lats'],['biceps','rearDelt','upperBack']),'水平划船':(['upperBack','lats'],['biceps','rearDelt']),
 '肩上推举':(['frontDelt','sideDelt'],['triceps','upperBack']),'侧平举':(['sideDelt'],['upperBack']),'肩后束':(['rearDelt'],['upperBack']),
 '二头弯举':(['biceps'],['forearm']),'三头伸展':(['triceps'],[]),'蹲与腿举':(['quads','glutes'],['hamstrings','lowerBack']),
 '膝伸':(['quads'],[]),'膝屈':(['hamstrings'],['calves']),'小腿提踵':(['calves'],[]),'单腿蹲':(['quads','glutes'],['hamstrings']),
 '臀推':(['glutes'],['hamstrings']),'髋外展':(['abductors'],[]),'髋铰链':(['hamstrings','glutes'],['lowerBack','upperBack']),
 '核心抗伸展':(['abs'],['frontDelt']),'卷腹':(['abs'],[]),'举膝':(['abs'],['forearm']),
 '直臂下压':(['lats'],['triceps','rearDelt']),'耸肩':(['upperBack'],['forearm']),'背伸展':(['lowerBack','glutes'],['hamstrings']),
 '核心抗侧屈':(['abs'],['abductors','sideDelt']),'旋转':(['abs'],[]),'前平举':(['frontDelt'],['upperChest','sideDelt']),
 '双杠臂屈伸':(['triceps','chest'],['frontDelt']),'登阶':(['quads','glutes'],['hamstrings','calves']),'核心抗旋转':(['abs'],['glutes','frontDelt'])}
CARDIO_MUSCLES={'treadmill':(['quads','calves'],['glutes','hamstrings']),'exercise-bike':(['quads'],['calves','glutes']),
 'elliptical':(['quads','glutes'],['calves']),'rowing-ergometer':(['quads','lats'],['upperBack','biceps']),'stair-climber':(['glutes','quads'],['calves'])}
# Exercises whose muscles differ from the rest of their movement pattern.
EXERCISE_MUSCLES={'barbell-deadlift':(['glutes','hamstrings','lowerBack'],['quads','upperBack','forearm']),
 'barbell-row':(['upperBack','lats'],['biceps','rearDelt','lowerBack']),'front-squat':(['quads'],['glutes','abs','upperBack']),
 'goblet-squat':(['quads','glutes'],['abs']),'ab-wheel':(['abs'],['lats','frontDelt']),'dead-bug':(['abs'],['quads']),'bird-dog':(['abs','lowerBack'],['glutes','frontDelt']),'dumbbell-pullover':(['lats'],['chest','triceps'])}
# Which pose has the target muscle shortened; 'a' means the clip starts at the top and lowers first (squat, push-up).
CONTRACTED_A={'barbell-squat','smith-squat','hack-squat','dumbbell-lunge','romanian-deadlift','push-up',
 'front-squat','goblet-squat','bulgarian-split-squat','dumbbell-romanian-deadlift','lying-triceps-extension','ab-wheel','dip','dumbbell-fly'}
FACING={'barbell-bench-press':(0,-1),'dumbbell-bench-press':(0,-1),'incline-dumbbell-press':(1,-1),'dumbbell-row':(0,1),'push-up':(0,1),'plank':(0,1),
 'leg-press':(1,-.6),'lying-leg-curl':(0,1),'hip-thrust':(0,-1),'crunch':(0,-1),
 'incline-barbell-press':(1,-1),'dumbbell-fly':(0,-1),'lying-triceps-extension':(0,-1),'barbell-row':(0,1),'bent-over-reverse-fly':(0,1),
 'dumbbell-kickback':(0,1),'glute-bridge':(0,-1),'dead-bug':(0,-1),'ab-wheel':(0,1),'incline-push-up':(0,1),'chest-supported-dumbbell-row':(0,1),'dumbbell-pullover':(0,-1),'bird-dog':(0,1),'reverse-crunch':(0,-1),'concentration-curl':(1,0)}

def unit(v):
 l=math.hypot(*v);return (v[0]/l,v[1]/l) if l>1e-9 else (1,0)
def local(p,q):
 u=unit((q[0]-p[0],q[1]-p[1]));return u,(-u[1],u[0]),math.hypot(q[0]-p[0],q[1]-p[1])
def at(p,u,n,L,t,s):return (p[0]+u[0]*t*L+n[0]*s,p[1]+u[1]*t*L+n[1]*s)
def cubic(c1,c2,e):return f'C {c1[0]:g} {c1[1]:g} {c2[0]:g} {c2[1]:g} {e[0]:g} {e[1]:g}'
K=.5523
def limb(r1,r2,plus=0,minus=0):
 """Tapered bone with round caps; plus/minus swell the two sides (calf, biceps, quads)."""
 def build(q):
  p,e=q;u,n,L=local(p,e);rm=(r1+r2)/2
  def side(sg,b):return [at(p,u,n,L,.3,sg*(r1+(r2-r1)*.3+b*rm*1.4)),at(p,u,n,L,.68,sg*(r1+(r2-r1)*.68+b*rm*.5))]
  a0,a1=at(p,u,n,L,0,r1),at(p,u,n,L,1,r2);b1,b0=at(p,u,n,L,1,-r2),at(p,u,n,L,0,-r1)
  cp,cm=side(1,plus),side(-1,minus)
  d=f'M {a0[0]:g} {a0[1]:g} '+cubic(cp[0],cp[1],a1)
  d+=' '+cubic(at(p,u,n,L,1+K*r2/max(L,1),r2),at(e,u,n,1,r2,K*r2),at(e,u,n,1,r2,0))
  d+=' '+cubic(at(e,u,n,1,r2,-K*r2),at(p,u,n,L,1+K*r2/max(L,1),-r2),b1)
  d+=' '+cubic(cm[1],cm[0],b0)
  d+=' '+cubic(at(p,u,n,L,-K*r1/max(L,1),-r1),at(p,u,n,1,-r1,-K*r1),at(p,u,n,1,-r1,0))
  d+=' '+cubic(at(p,u,n,1,-r1,K*r1),at(p,u,n,L,-K*r1/max(L,1),r1),a0)+' Z'
  return d
 return build
def profile(front,back,ts=(0,.25,.65,1)):
 """Trunk outline along neck→hip: half-widths at the given t on each side."""
 def build(q):
  p,e=q;u,n,L=local(p,e)
  F=[at(p,u,n,L,t,w) for t,w in zip(ts,front)];B=[at(p,u,n,L,t,-w) for t,w in zip(ts,back)]
  def run(P):
   out=[]
   for i in range(len(P)-1):
    a,b=P[i],P[i+1];pa=P[i-1] if i else a;pb=P[i+2] if i+2<len(P) else b
    out.append(cubic((a[0]+(b[0]-pa[0])/6,a[1]+(b[1]-pa[1])/6),(b[0]-(pb[0]-a[0])/6,b[1]-(pb[1]-a[1])/6),b))
   return out
  bottom=at(p,u,n,L,1+min(front[-1],back[-1])*.9/max(L,1),(front[-1]-back[-1])/2);top=at(p,u,n,L,-min(front[0],back[0])*.8/max(L,1),(front[0]-back[0])/2)
  d=f'M {F[0][0]:g} {F[0][1]:g} '+' '.join(run(F))
  d+=' '+cubic(at(p,u,n,L,1+.15,front[-1]),at(p,u,n,L,1+.15,front[-1]*.4),bottom)+' '+cubic(at(p,u,n,L,1+.15,-back[-1]*.4),at(p,u,n,L,1+.15,-back[-1]),B[-1])
  d+=' '+' '.join(run(B[::-1]))
  d+=' '+cubic(at(p,u,n,L,-.08,-back[0]),at(p,u,n,L,-.08,-back[0]*.4),top)+' '+cubic(at(p,u,n,L,-.08,front[0]*.4),at(p,u,n,L,-.08,front[0]),F[0])+' Z'
  return d
 return build
def lens(t0,t1,s0,s1,sign=1,inner=-1.5):
 """Muscle belly lying on a bone between t0 and t1, from offset s0 out to s1 on one side."""
 def build(q):
  p,e=q;u,n,L=local(p,e);g=lambda t,o:at(p,u,n,L,t,sign*o);dt=t1-t0
  A,B=g(t0,s0),g(t1,s0)
  return f'M {A[0]:g} {A[1]:g} '+cubic(g(t0+dt*.18,s1),g(t1-dt*.18,s1),B)+' '+cubic(g(t1-dt*.25,s0+inner),g(t0+dt*.25,s0+inner),A)+' Z'
 return build

def path(points): return 'M '+' L '.join(f'{x:g} {y:g}' for x,y in points)
def circle(x,y,r):
 k=r*.55228475
 return f'M {x+r:g} {y:g} C {x+r:g} {y+k:g} {x+k:g} {y+r:g} {x:g} {y+r:g} C {x-k:g} {y+r:g} {x-r:g} {y+k:g} {x-r:g} {y:g} C {x-r:g} {y-k:g} {x-k:g} {y-r:g} {x:g} {y-r:g} C {x+k:g} {y-r:g} {x+r:g} {y-k:g} {x+r:g} {y:g} Z'
def rect(x,y,w,h):return path([(x,y),(x+w,y),(x+w,y+h),(x,y+h)])+' Z'
PERIOD=3.6;FRAMES=13
PARENT={'neck':'hip','head':'neck','nearShoulder':'neck','farShoulder':'neck','nearElbow':'nearShoulder','farElbow':'farShoulder',
 'nearHand':'nearElbow','farHand':'farElbow','nearHip':'hip','farHip':'hip','nearKnee':'nearHip','farKnee':'farHip','nearFoot':'nearKnee','farFoot':'farKnee'}
LIMB={s+m:(s+r,s+e) for s in ['near','far'] for r,m,e in [('Shoulder','Elbow','Hand'),('Hip','Knee','Foot')]}
def lerp(a,b,t):return (a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t)
def sub(a,b):return (a[0]-b[0],a[1]-b[1])
def add(a,b):return (a[0]+b[0],a[1]+b[1])
def norm(v):return math.hypot(*v)
def polar(u,v,t):
 # Rotate and scale a bone between two poses instead of sliding its end in a straight line.
 lu,lv=norm(u),norm(v)
 if lu<1e-6 or lv<1e-6:return lerp(u,v,t)
 au,av=math.atan2(u[1],u[0]),math.atan2(v[1],v[0]);da=(av-au+math.pi)%(2*math.pi)-math.pi
 l=lu+(lv-lu)*t;a=au+da*t;return (l*math.cos(a),l*math.sin(a))
def same(a,b):return abs(a[0]-b[0])<1e-6 and abs(a[1]-b[1])<1e-6
def interpolate(A,B,t):
 """Skeleton in-between: joints planted in both poses stay planted (two-bone IK), the rest follow their parent bone."""
 P={'hip':lerp(A['hip'],B['hip'],t)}
 for j in ['neck','head','nearShoulder','farShoulder','nearElbow','nearHand','farElbow','farHand','nearHip','farHip','nearKnee','nearFoot','farKnee','farFoot']:
  if j not in A:continue
  if same(A[j],B[j]):P[j]=A[j];continue
  if j in LIMB and same(A[LIMB[j][1]],B[LIMB[j][1]]):
   r,e=LIMB[j];R,E=P[r],A[e]
   l1=norm(sub(A[j],A[r]))+(norm(sub(B[j],B[r]))-norm(sub(A[j],A[r])))*t
   l2=norm(sub(A[e],A[j]))+(norm(sub(B[e],B[j]))-norm(sub(A[e],A[j])))*t
   d=max(abs(l1-l2)+1e-6,min(l1+l2-1e-6,norm(sub(E,R))))
   ca=max(-1,min(1,(l1*l1+d*d-l2*l2)/(2*l1*d)));base=math.atan2(E[1]-R[1],E[0]-R[0])
   ref=A if abs((A[e][0]-A[r][0])*(A[j][1]-A[r][1])-(A[e][1]-A[r][1])*(A[j][0]-A[r][0]))>1e-6 else B
   side=1 if (ref[e][0]-ref[r][0])*(ref[j][1]-ref[r][1])-(ref[e][1]-ref[r][1])*(ref[j][0]-ref[r][0])>0 else -1
   ang=base+side*math.acos(ca);P[j]=(R[0]+l1*math.cos(ang),R[1]+l1*math.sin(ang));continue
  P[j]=add(P[PARENT[j]],polar(sub(A[j],A[PARENT[j]]),sub(B[j],B[PARENT[j]]),t))
 return P
class Drawing:
 def __init__(self,id,title): self.id=id;self.title=title;self.shapes=[];self.poses=[]
 def shape(self,build,a,b=None,stroke=INK,width=7,fill='none',opacity=1):
  self.shapes.append(dict(build=build,a=list(a),b=list(b or a),stroke=stroke,width=width,fill=fill,opacity=opacity))
 def line(self,points,end=None,color=MACHINE,width=5,opacity=1):self.shape(path,points,end,stroke=color,width=width,opacity=opacity)
 def c(self,p,r,end=None,color=INK):self.shape(lambda q:circle(*q[0],r),[p],[end or p],stroke='none',fill=color,width=0)
 def box(self,x,y,w,h,color=PALE):self.shape(lambda q:rect(q[0][0],q[0][1],w,h),[(x,y)],stroke='none',fill=color,width=0)
 def follow(self,pa,pb):
  """Equipment points that keep a fixed offset from a joint in both poses move with that joint."""
  best=None
  for A,B in self.poses:
   for j in A:
    oa,ob=sub(pa,A[j]),sub(pb,B[j])
    if same(oa,ob) and norm(oa)<=80 and (best is None or norm(oa)<best[0]):best=(norm(oa),(A,B),j,oa)
  return best
 def frames(self,shape):
  out=[]
  for k in range(FRAMES):
   t=k/(FRAMES-1);poses=[interpolate(A,B,t) for A,B in self.poses];pts=[]
   if self.id in {'russian-twist','pallof-press'}:
    for P,(A,B) in zip(poses,self.poses):
     for side in ['near','far']:
      shoulder,elbow,hand=(side+j for j in ['Shoulder','Elbow','Hand'])
      R=P[shoulder];E=lerp(A[hand],B[hand],t)
      l1=norm(sub(A[elbow],A[shoulder]))*(1-t)+norm(sub(B[elbow],B[shoulder]))*t
      l2=norm(sub(A[hand],A[elbow]))*(1-t)+norm(sub(B[hand],B[elbow]))*t
      dist=max(abs(l1-l2)+1e-6,min(l1+l2-1e-6,norm(sub(E,R))))
      base=math.atan2(E[1]-R[1],E[0]-R[0]);ang=math.acos(max(-1,min(1,(l1*l1+dist*dist-l2*l2)/(2*l1*dist))))
      choices=[(R[0]+l1*math.cos(base+sign*ang),R[1]+l1*math.sin(base+sign*ang)) for sign in [1,-1]]
      P[elbow]=min(choices,key=lambda q:norm(sub(q,P[elbow])));P[hand]=E
   for pa,pb in zip(shape['a'],shape['b']):
    if same(pa,pb):pts.append(pa);continue
    hit=self.follow(pa,pb)
    if hit:
     _,(A,B),j,off=hit;pts.append(add(poses[self.poses.index((A,B))][j],off))
    else:pts.append(lerp(pa,pb,t))
   out.append(shape['build'](pts))
  return out
 def bench(self,a=(95,179),b=(250,179)):
  self.line([a,b],color=MACHINE,width=13);self.line([(a[0]+15,a[1]+6),(a[0]+15,231)],color=MACHINE);self.line([(b[0]-14,b[1]+6),(b[0]-14,231)],color=MACHINE)
 def tower(self,x=280,stack=True):
  self.box(x-18,38,34,187);self.line([(x-22,229),(x+24,229)],width=8);self.line([(x,42),(x,211)],width=4);self.c((x,43),10,color=MACHINE)
  if stack:self.stack(x)
 def stack(self,x,low=196,high=164):
  # Plates stay at the bottom; the pinned top plates rise while the cable is pulled.
  for i in range(3):self.box(x-12,204+i*7,24,5,color=MACHINE)
  for i in range(3):self.shape(lambda q:rect(q[0][0],q[0][1],24,5),[(x-12,low-i*7)],[(x-12,high-i*7)],stroke='none',fill=LOAD,width=0)
 def human(self,a,b=None,front=False,rear=False):
  b=b or a;self.poses.append((a,b))
  primary,secondary=self.muscles;work=set(primary)|set(secondary)
  def tone(m,far=False):return (M1F if far else M1) if m in primary else (M2F if far else M2)
  fx,fy=unit(FACING.get(self.id,(1,0)))
  def side_of(j0,j1,j2,flip=False):
   """Which side of bone j0→j1 the folding segment lies on (biceps, hamstrings, calf); falls back to facing when the limb is straight."""
   best=0
   for P in (a,b):
    u,n,_=local(P[j0],P[j1]);v=(P[j2][0]-P[j0][0],P[j2][1]-P[j0][1]);dv=v[0]*n[0]+v[1]*n[1]
    if abs(dv)>abs(best):best=dv
   if abs(best)<4:
    u,n,_=local(a[j0],a[j1]);f=fx*n[0]+fy*n[1];return (1 if f>=0 else -1)*(-1 if flip else 1)
   return 1 if best>0 else -1
  def seg(j0,j1,builder,color):self.shape(builder,[a[j0],a[j1]],[b[j0],b[j1]],stroke='none',fill=color,width=0)
  def muscle(j0,j1,m,builder,far=False):
   if m in work:seg(j0,j1,builder,tone(m,far))
  def leg(sd,far):
   body=GHOST if far and not front else INK
   H,Kn,F=sd+'Hip',sd+'Knee',sd+'Foot'
   ham=0 if front else side_of(H,Kn,F,flip=True);calf=0 if front else side_of(Kn,F,H)
   seg(H,Kn,limb(8.5,6,.25 if front else (.3 if ham<0 else .15),.25 if front else (.3 if ham>0 else .15)),body)
   seg(Kn,F,limb(5.6,3.6,.35 if calf>0 else .05,.35 if calf<0 else .05),body)
   if front:
    muscle(H,Kn,'quads',lens(.12,.88,-5,5.5,1,-10.5),far)
    out=1 if (a[H][0]-a['hip'][0])*local(a[H],a[Kn])[1][0]>=0 else -1
    muscle(H,Kn,'abductors',lens(-.16,.36,1,10.5,out),far);muscle(H,Kn,'glutes',lens(-.12,.3,1,10,out),far)
   else:
    muscle(H,Kn,'quads',lens(.1,.9,-.5,8.4,-ham),far);muscle(H,Kn,'hamstrings',lens(.12,.88,-.5,8,ham),far)
    muscle(Kn,F,'calves',lens(.08,.62,-.5,7.4,calf),far)
   self.shape(lambda q:limb(3.4,2.6)([q[0],q[1]]),[a[F],(a[F][0]+13,a[F][1])],[b[F],(b[F][0]+13,b[F][1])],stroke='none',fill=body,width=0)
  def arm(sd,far):
   body=GHOST if far and not front else INK
   S,E,Hd=sd+'Shoulder',sd+'Elbow',sd+'Hand'
   bi=0 if front else side_of(S,E,Hd);fl=0 if front else side_of(E,Hd,S)
   seg(S,E,limb(6.2,4.6,.22 if bi>=0 else .12,.22 if bi<0 else .12),body);seg(E,Hd,limb(4.6,3.3,.2 if fl>0 else .05,.2 if fl<0 else .05),body)
   if front:
    muscle(S,E,'biceps',lens(.2,.85,-3.5,4,1,-7),far);muscle(S,E,'triceps',lens(.15,.8,-3.5,4,-1,-7),far)
   else:
    muscle(S,E,'biceps',lens(.18,.86,-.3,5.8,bi),far);muscle(S,E,'triceps',lens(.12,.84,-.3,5.6,-bi),far)
    muscle(E,Hd,'forearm',lens(.05,.6,-.3,4.6,fl),far)
   for m,off in [('frontDelt',3),('sideDelt',0),('rearDelt',-3)]:
    if m in work and not (front and m=='rearDelt' and not rear):
     ox,oy=(0,0) if front else (fx*off,fy*off)
     self.c((a[S][0]+ox,a[S][1]+oy),7.2,(b[S][0]+ox,b[S][1]+oy),tone(m,far));break
   self.c(a[Hd],4.4,b[Hd],GHOST if far and not front else SKIN)
  def torso():
   if front:
    shape=[8,20,18.5,13.5,15];seg('neck','hip',profile(shape,shape,(0,.12,.32,.68,1)),INK)
    for sg in (1,-1):
     muscle('neck','hip','chest' if 'chest' in work else 'upperChest',lens(.12 if 'chest' in work else .1,.4 if 'chest' in work else .28,2.5,17,sg,-1))
     muscle('neck','hip','lats',lens(.2,.64,11,19,sg,-4))
     muscle('neck','hip','upperBack',lens(-.02,.16,6,17,sg,-3))
    muscle('neck','hip','abs',lens(.44,.92,-6,6.5,1,-12.5))
   else:
    u,n,_=local(a['neck'],a['hip']);f=1 if fx*n[0]+fy*n[1]>=0 else -1
    fr,bk=[6,14,10,11.5],[6,12.5,9.5,13]
    seg('neck','hip',profile(fr if f>0 else bk,bk if f>0 else fr),INK)
    muscle('neck','hip','chest',lens(.08,.46,1.5,15.5,f));muscle('neck','hip','upperChest',lens(.06,.3,2,13.5,f))
    muscle('neck','hip','abs',lens(.44,.92,1.5,10.5,f));muscle('neck','hip','lats',lens(.18,.64,1.5,12.5,-f))
    muscle('neck','hip','upperBack',lens(-.04,.3,1.5,12.5,-f));muscle('neck','hip','lowerBack',lens(.6,.9,1.5,9.5,-f))
    muscle('neck','hip','glutes',lens(.8,1.12,2,14.5,-f))
  order=['far','near']
  for sd in order[:1]:
   if sd+'Hip' in a:leg(sd,True)
   if sd+'Shoulder' in a:arm(sd,True)
  torso()
  if 'nearHip' in a:leg('near',False)
  seg('head','neck',limb(4.6,5.6),SKIN);self.c(a['head'],12,b['head'],SKIN)
  if 'nearShoulder' in a:arm('near',False)
 def dumbbells(self,a,b,sides=['near','far']):
  for s in sides:
   x,y=a[s+'Hand'];u,v=b[s+'Hand'];self.line([(x-10,y),(x+10,y)],[(u-10,v),(u+10,v)],color=LOAD,width=4,opacity=.55 if s=='far' else 1)
   for o in [-9,9]:self.line([(x+o,y-6),(x+o,y+6)],[(u+o,v-6),(u+o,v+6)],color=LOAD,width=7,opacity=.55 if s=='far' else 1)
 def plate(self,a,b,r=15):
  # A barbell seen from the side: plate, collar and sleeve end-on.
  self.c(a,r,b,LOAD);self.c(a,r*.42,b,'#0D0E0C');self.c(a,r*.22,b,LOAD)
 def bar(self,a,b,width=65):
  self.line([(a[0]-width/2,a[1]),(a[0]+width/2,a[1])],[(b[0]-width/2,b[1]),(b[0]+width/2,b[1])],color=LOAD,width=4)
  for o in [-width/2+5,width/2-5]:self.line([(a[0]+o,a[1]-11),(a[0]+o,a[1]+11)],[(b[0]+o,b[1]-11),(b[0]+o,b[1]+11)],color=LOAD,width=8)
 def bell(self,a,b):
  # One dumbbell held upright in both hands (goblet), seen from the side.
  self.line([(a[0],a[1]-11),(a[0],a[1]+11)],[(b[0],b[1]-11),(b[0],b[1]+11)],color=LOAD,width=5)
  for o in [-10,10]:self.line([(a[0]-6,a[1]+o),(a[0]+6,a[1]+o)],[(b[0]-6,b[1]+o),(b[0]+6,b[1]+o)],color=LOAD,width=7)
 def ends(self,a,b,sides=['near','far']):
  # Neutral-grip dumbbells seen from the front: only the end plate shows.
  for s in sides:self.c(a[s+'Hand'],8,b[s+'Hand'],LOAD)
 def save(self):
  def fmt(d):return __import__('re').sub(r'-?\d+\.\d+',lambda m:f'{float(m.group()):.1f}'.rstrip('0').rstrip('.'),d)
  names=lambda ms:'、'.join(MUSCLE_NAMES[m] for m in ms)
  attrs=f'xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 250" data-period="{PERIOD:g}" data-contracted="{self.contracted}" data-tempo="{self.tempo}" data-primary="{names(self.muscles[0])}" data-secondary="{names(self.muscles[1])}"'
  lines=[f'<svg {attrs}>',f'<title>{self.title} · 波吉原创动作示意</title>', '<desc>骨骼插值的连续动作：关节保持长度，着地或握住的点保持不动。橙色为主要训练肌群，浅橙为辅助肌群，亮绿为负重。</desc>']
  # Loads sit in the hands or on the shoulders, so they always draw over the body.
  shapes=sorted(self.shapes,key=lambda s:(s['fill'] in (LOAD,'#0D0E0C') or s['stroke']==LOAD) and bool(self.poses))
  for i,s in enumerate(shapes):
   frames=[fmt(f) for f in self.frames(s)]
   lines.append(f'<path id="p{i}" d="{frames[0]}" stroke="{s["stroke"]}" stroke-width="{s["width"]}" fill="{s["fill"]}" opacity="{s["opacity"]}" stroke-linecap="round" stroke-linejoin="round">')
   if len(set(frames))>1:
    loop=frames+frames[-2::-1];times=';'.join(f'{k/(len(loop)-1):.4g}' for k in range(len(loop)))
    lines.append(f'<animate attributeName="d" dur="{PERIOD:g}s" repeatCount="indefinite" values="{';'.join(loop)}" keyTimes="{times}" calcMode="linear"/>')
   lines.append('</path>')
  lines.append('</svg>');(OUT/(self.id+'.svg')).write_text('\n'.join(lines))

def pose(head=(174,61),neck=(174,82),hip=(180,161),shoulder=(180,98),elbow=(207,124),hand=(232,98),knee=(224,168),foot=(228,224)):
 p=dict(head=head,neck=neck,hip=hip,nearHip=hip,nearShoulder=shoulder,nearElbow=elbow,nearHand=hand,nearKnee=knee,nearFoot=foot)
 for k in ['Hip','Shoulder','Elbow','Hand','Knee','Foot']:p['far'+k]=(p['near'+k][0]-9,p['near'+k][1]-2)
 return p

def front(hipY=159):
 return dict(head=(180,57),neck=(180,79),hip=(180,hipY),nearHip=(190,hipY),farHip=(170,hipY),nearShoulder=(198,91),farShoulder=(162,91),nearElbow=(221,123),farElbow=(139,123),nearHand=(221,159),farHand=(139,159),nearKnee=(199,194),farKnee=(161,194),nearFoot=(204,227),farFoot=(156,227))
def stand(**kw):
 """Standing side view with arms hanging; override any joint."""
 base=dict(head=(170,48),neck=(176,70),hip=(180,146),shoulder=(177,86),elbow=(180,118),hand=(184,150),knee=(184,186),foot=(176,225))
 base.update(kw);return pose(**base)
def turn(p,pivot,deg,shift=(0,0)):
 """Rotate a whole pose about pivot (screen degrees, y down) and move it."""
 r=math.radians(deg);c,s=math.cos(r),math.sin(r)
 return {k:(pivot[0]+(v[0]-pivot[0])*c-(v[1]-pivot[1])*s+shift[0],pivot[1]+(v[0]-pivot[0])*s+(v[1]-pivot[1])*c+shift[1]) for k,v in p.items()}
def upd(a,**kw):
 # Moving a near shoulder or hip carries the far one with it, so the far limbs never detach from the trunk.
 out=dict(a,**kw)
 for j in ['Shoulder','Hip']:
  if 'near'+j in kw and 'far'+j not in kw and 'far'+j in a:out['far'+j]=add(kw['near'+j],sub(a['far'+j],a['near'+j]))
 return out
def rigid(a,pivot,shoulder_y,planted=('nearHand','farHand')):
 """Rotate a whole straight body about the toes until the shoulder reaches shoulder_y; planted hands stay and elbows re-solve."""
 v=sub(a['nearShoulder'],pivot);r=norm(v)
 ang=math.atan2(shoulder_y-pivot[1],-math.sqrt(max(r*r-(shoulder_y-pivot[1])**2,0)))-math.atan2(v[1],v[0])
 c,sn=math.cos(ang),math.sin(ang);rot=lambda p:(pivot[0]+(p[0]-pivot[0])*c-(p[1]-pivot[1])*sn,pivot[1]+(p[0]-pivot[0])*sn+(p[1]-pivot[1])*c)
 b={k:(v if k in planted else rot(v)) for k,v in a.items()}
 for sd in ['near','far']:
  S,E,H=b[sd+'Shoulder'],a[sd+'Elbow'],b[sd+'Hand'];l1,l2=norm(sub(a[sd+'Elbow'],a[sd+'Shoulder'])),norm(sub(a[sd+'Hand'],a[sd+'Elbow']))
  d=max(abs(l1-l2)+1e-6,min(l1+l2-1e-6,norm(sub(H,S))));base=math.atan2(H[1]-S[1],H[0]-S[0]);k=math.acos(max(-1,min(1,(l1*l1+d*d-l2*l2)/(2*l1*d))))
  cands=[(S[0]+l1*math.cos(base+g*k),S[1]+l1*math.sin(base+g*k)) for g in (1,-1)];b[sd+'Elbow']=max(cands,key=lambda q:q[0])
 return b
# Explicit views for movements that are ambiguous when projected onto a generic side pose.
def draw_library_update(d,id):
 if id=='hip-abduction':
  d.box(145,88,70,80);d.line([(145,163),(215,163)],width=13);d.line([(180,167),(180,225)],width=8)
  d.line([(116,228),(244,228)],width=8);d.tower(308)
  a=upd(front(151),nearElbow=(222,126),nearHand=(224,157),farElbow=(138,126),farHand=(136,157),nearKnee=(202,184),farKnee=(158,184),nearFoot=(207,224),farFoot=(153,224))
  b=upd(a,nearKnee=(241,181),farKnee=(119,181),nearFoot=(249,224),farFoot=(111,224))
  for side,sign in [('near',1),('far',-1)]:
   j=side+'Knee';d.line([(180,166),add(a[j],(sign*10,0))],[(180,166),add(b[j],(sign*10,0))],width=5)
   d.line([add(a[j],(sign*10,-8)),add(a[j],(sign*10,9))],[add(b[j],(sign*10,-8)),add(b[j],(sign*10,9))],width=12)
  d.human(a,b,True)
 elif id=='russian-twist':
  d.line([(60,232),(306,232)],color=LIME,width=7)
  a=pose(head=(157,102),neck=(165,125),hip=(186,198),shoulder=(184,139),elbow=(142,148),hand=(114,166),knee=(235,186),foot=(260,225))
  a.update(nearHip=(194,198),farHip=(176,196),farShoulder=(151,143),farElbow=(126,155),farHand=(114,166),farKnee=(216,183),farFoot=(240,223))
  b=upd(a,head=(174,102),neck=(173,125),nearShoulder=(185,143),farShoulder=(163,137),nearElbow=(215,148),farElbow=(220,154),nearHand=(238,166),farHand=(238,166))
  d.human(a,b,True);d.c(a['nearHand'],10,b['nearHand'],LOAD)
 elif id in ['bent-over-reverse-fly','cable-reverse-fly']:
  if id=='bent-over-reverse-fly':
   a=upd(front(164),head=(234,107),neck=(217,126),nearShoulder=(237,139),farShoulder=(197,139),nearElbow=(238,175),farElbow=(198,175),nearHand=(225,205),farHand=(215,205),nearKnee=(209,193),farKnee=(155,193),nearFoot=(215,225),farFoot=(145,225))
   b=upd(a,nearElbow=(280,151),farElbow=(151,151),nearHand=(315,135),farHand=(115,135))
  else:
   d.tower(30);d.tower(330)
   a=upd(front(),nearElbow=(197,115),farElbow=(163,115),nearHand=(150,106),farHand=(210,106))
   b=upd(a,nearElbow=(244,97),farElbow=(116,97),nearHand=(280,95),farHand=(80,95))
   d.line([(30,96),a['nearHand']],[(30,96),b['nearHand']],width=2.5)
   d.line([(330,96),a['farHand']],[(330,96),b['farHand']],width=2.5)
  d.human(a,b,True,rear=True)
  if id=='bent-over-reverse-fly':d.dumbbells(a,b)
  else:
   for side in ['near','far']:d.c(a[side+'Hand'],4,b[side+'Hand'],LOAD)
 elif id=='face-pull':
  d.tower(310);d.c((310,85),8,color=MACHINE)
  a=upd(front(),nearElbow=(232,106),farElbow=(213,101),nearHand=(262,93),farHand=(252,91))
  b=upd(a,nearElbow=(240,106),farElbow=(124,106),nearHand=(199,74),farHand=(159,74))
  d.line([(310,85),(279,92)],[(310,85),(239,80)],width=3)
  d.line([(279,92),a['nearHand']],[(239,80),b['nearHand']],width=4)
  d.line([(279,92),a['farHand']],[(239,80),b['farHand']],width=4)
  d.human(a,b,True,rear=True)
  for side in ['near','far']:d.c(a[side+'Hand'],4,b[side+'Hand'],LOAD)
 elif id=='pec-deck':
  d.box(145,88,70,76);d.line([(141,166),(219,166)],width=13);d.line([(180,171),(180,229)],width=8)
  d.line([(82,228),(82,52),(278,52),(278,228)],width=6);d.tower(310)
  a=upd(front(153),nearKnee=(219,187),farKnee=(141,187),nearFoot=(219,225),farFoot=(141,225),nearElbow=(235,108),farElbow=(125,108),nearHand=(253,91),farHand=(107,91))
  b=upd(a,nearElbow=(208,112),farElbow=(152,112),nearHand=(190,130),farHand=(170,130))
  d.line([(264,52),a['nearHand']],[(264,52),b['nearHand']],width=5)
  d.line([(96,52),a['farHand']],[(96,52),b['farHand']],width=5)
  d.human(a,b,True)
 elif id=='dumbbell-fly':
  d.contracted='b';d.bench((141,121),(218,185))
  d.shape(lambda q:path(q)+' Z',[(126,119),(153,103),(231,170),(204,187)],stroke=MACHINE,fill=PALE,width=2)
  a=pose(head=(143,90),neck=(156,106),hip=(209,161),shoulder=(171,113),elbow=(226,104),hand=(265,125),knee=(243,180),foot=(251,223))
  a.update(farShoulder=(146,126),nearHip=(218,157),farHip=(200,168),farElbow=(101,156),farHand=(69,172),farKnee=(222,195),farFoot=(228,226))
  b=upd(a,nearElbow=(178,82),nearHand=(190,53),farElbow=(152,91),farHand=(183,61))
  d.human(a,b);d.dumbbells(a,b)
 elif id=='incline-push-up':
  d.contracted='a';d.bench((80,152),(165,152))
  a=pose(head=(120,66),neck=(140,82),hip=(214,153),shoulder=(151,85),elbow=(147,115),hand=(145,145),knee=(255,191),foot=(289,225))
  a.update(farHand=(136,143),farElbow=(138,113));b=rigid(a,a['nearFoot'],134)
  d.human(a,b)
 elif id=='chest-supported-dumbbell-row':
  d.bench((139,115),(218,179))
  d.shape(lambda q:path(q)+' Z',[(126,113),(144,99),(230,165),(212,181)],stroke=MACHINE,fill=PALE,width=2)
  a=pose(head=(125,75),neck=(140,95),hip=(216,156),shoulder=(153,112),elbow=(153,153),hand=(156,190),knee=(240,194),foot=(227,225))
  b=upd(a,nearElbow=(200,134),nearHand=(178,154),farElbow=(191,132),farHand=(169,152))
  d.human(a,b);d.dumbbells(a,b)
 elif id=='single-arm-cable-row':
  d.tower(294);d.c((294,112),8,color=MACHINE)
  a=pose(head=(167,60),neck=(168,82),hip=(166,150),shoulder=(174,96),elbow=(210,110),hand=(244,119),knee=(200,188),foot=(209,225))
  a.update(farElbow=(168,124),farHand=(180,151),farKnee=(146,187),farFoot=(133,225))
  b=upd(a,nearElbow=(146,121),nearHand=(183,146))
  d.line([(294,112),a['nearHand']],[(294,112),b['nearHand']],width=3)
  d.human(a,b);d.c(a['nearHand'],4,b['nearHand'],LOAD)
 elif id=='dumbbell-pullover':
  d.contracted='a';d.bench((92,182),(245,182))
  a=pose(head=(99,155),neck=(119,164),hip=(202,170),shoulder=(140,166),elbow=(143,118),hand=(143,72),knee=(245,190),foot=(250,224))
  a.update(farHand=(140,73));b=upd(a,nearElbow=(106,128),nearHand=(67,130),farElbow=(99,125),farHand=(64,131))
  d.human(a,b);d.bell(a['nearHand'],b['nearHand'])
 elif id=='overhead-dumbbell-extension':
  d.bench((145,166),(215,166));d.line([(148,160),(145,93)],width=9)
  a=upd(front(155),nearKnee=(219,189),farKnee=(141,189),nearFoot=(220,225),farFoot=(140,225),nearElbow=(203,55),farElbow=(157,55),nearHand=(184,88),farHand=(176,88))
  b=upd(a,nearHand=(188,20),farHand=(180,20));d.human(a,b,True);d.bell((180,88),(184,20))
 elif id=='concentration-curl':
  d.bench((137,168),(220,168))
  a=pose(head=(175,80),neck=(181,104),hip=(181,158),shoulder=(195,122),elbow=(211,154),hand=(249,185),knee=(229,175),foot=(251,225))
  a.update(farKnee=(142,180),farFoot=(127,225),farElbow=(158,147),farHand=(143,172))
  b=upd(a,nearHand=(209,117));d.human(a,b);d.dumbbells(a,b,['near'])
 elif id=='seated-calf-raise':
  d.bench((125,168),(190,168));d.box(228,230,53,8);d.line([(114,229),(204,229),(232,183)],width=6)
  a=pose(head=(159,64),neck=(167,87),hip=(172,158),shoulder=(176,104),elbow=(204,126),hand=(230,145),knee=(236,164),foot=(251,224))
  b=upd(a,nearKnee=(237,155),farKnee=(228,153),nearFoot=(251,215),farFoot=(242,213),nearHand=(230,136),farHand=(221,134))
  d.line([(204,229),(240,175)],[(204,229),(240,166)],width=6)
  d.line([(221,153),(249,153)],[(221,144),(249,144)],width=11);d.human(a,b);d.plate((215,190),(213,182),12)
 elif id=='reverse-lunge':
  d.contracted='a';a=stand(hip=(180,146),knee=(190,187),foot=(185,225))
  a.update(farKnee=(174,185),farFoot=(169,225));b=pose(head=(181,87),neck=(185,109),hip=(175,179),shoulder=(187,124),elbow=(191,157),hand=(195,189),knee=(220,187),foot=(218,225))
  b.update(farKnee=(132,219),farFoot=(105,225));d.human(a,b);d.dumbbells(a,b)
 elif id=='step-up':
  d.box(214,195,79,37);d.line([(214,194),(293,194)],width=6)
  a=pose(head=(162,84),neck=(169,106),hip=(174,170),shoulder=(172,120),elbow=(177,151),hand=(182,184),knee=(219,169),foot=(240,188))
  a.update(farKnee=(147,197),farFoot=(137,225))
  b=pose(head=(199,35),neck=(205,57),hip=(210,121),shoulder=(207,71),elbow=(209,104),hand=(211,137),knee=(234,155),foot=(240,188))
  b.update(farKnee=(204,154),farFoot=(219,188));d.human(a,b);d.dumbbells(a,b)
 elif id=='cable-glute-kickback':
  d.tower(284);d.c((284,214),7,color=MACHINE)
  a=pose(head=(211,71),neck=(200,90),hip=(181,145),shoulder=(199,105),elbow=(233,114),hand=(260,116),knee=(163,184),foot=(164,225))
  a.update(farKnee=(188,185),farFoot=(206,225));b=upd(a,nearKnee=(132,174),nearFoot=(113,201))
  d.line([(284,214),a['nearFoot']],[(284,214),b['nearFoot']],width=3);d.human(a,b)
  d.line([add(a['nearFoot'],(-3,-4)),add(a['nearFoot'],(5,3))],[add(b['nearFoot'],(-3,-4)),add(b['nearFoot'],(5,3))],color=LOAD,width=6)
 elif id=='bird-dog':
  d.line([(40,232),(330,232)],color=LIME,width=7)
  a=pose(head=(114,135),neck=(132,152),hip=(210,165),shoulder=(139,154),elbow=(139,190),hand=(139,226),knee=(214,224),foot=(260,226))
  a.update(farKnee=(205,222),farFoot=(251,224));b=upd(a,nearElbow=(96,148),nearHand=(54,144),farKnee=(265,162),farFoot=(314,160))
  d.human(a,b)
 elif id=='reverse-crunch':
  d.line([(60,232),(301,232)],color=LIME,width=7)
  a=pose(head=(90,210),neck=(112,216),hip=(185,218),shoulder=(125,216),elbow=(151,224),hand=(175,226),knee=(205,174),foot=(250,176))
  b=upd(a,hip=(172,196),nearHip=(172,196),nearKnee=(155,156),nearFoot=(195,146),farKnee=(146,154),farFoot=(186,144));d.human(a,b)
 elif id=='pallof-press':
  d.tower(42);d.c((42,108),8,color=MACHINE)
  a=pose(head=(180,57),neck=(180,79),hip=(180,150),shoulder=(185,94),elbow=(202,118),hand=(205,111),knee=(201,190),foot=(215,225))
  a.update(farKnee=(154,191),farFoot=(140,225));b=upd(a,nearElbow=(229,100),nearHand=(262,101),farElbow=(220,98),farHand=(253,99))
  d.line([(42,108),a['nearHand']],[(42,108),b['nearHand']],width=3);d.human(a,b);d.c(a['nearHand'],4,b['nearHand'],LOAD)
 else:return False
 return True

known={entry['id'] for entry in CAT}
if args.only is not None and set(args.only)-known:parser.error('Unknown catalog IDs: '+', '.join(sorted(set(args.only)-known)))
generated=0
for entry in CAT:
 if args.only is not None and entry['id'] not in args.only:continue
 id=entry['id'];d=Drawing(id,entry['name']);d.muscles=CARDIO_MUSCLES.get(id) or EXERCISE_MUSCLES.get(id) or MOVEMENT_MUSCLES[entry['movementLabel']];d.contracted='a' if id in CONTRACTED_A else 'b';d.tempo='even' if entry['kind']=='cardio' else 'lift';d.line([(55,232),(306,232)],color=PALE,width=3)
 if draw_library_update(d,id):pass
 elif id in ['barbell-bench-press','dumbbell-bench-press','incline-dumbbell-press','incline-barbell-press','dumbbell-fly','lying-triceps-extension']:
  incline=id.startswith('incline');d.bench((109,98),(214,184)) if incline else d.bench()
  a=pose(head=(104,81) if incline else (93,151),neck=(122,101) if incline else (113,159),hip=(197,175),shoulder=(136,118) if incline else (131,156),elbow=(181,140),hand=(155,110) if incline else (146,130),knee=(244,190),foot=(247,224))
  b=upd(a,nearElbow=(145,75) if incline else (132,105),nearHand=(148,34) if incline else (133,57),farElbow=(138,78) if incline else (125,107),farHand=(140,37) if incline else (125,59))
  if id=='dumbbell-fly':a,b=b,upd(b,nearElbow=(154,122),nearHand=(166,104),farElbow=(110,124),farHand=(98,110))
  elif id=='lying-triceps-extension':a,b=b,upd(b,nearHand=(96,122),farHand=(89,124))
  d.human(a,b)
  d.plate(a['nearHand'],b['nearHand']) if 'barbell' in id or id=='lying-triceps-extension' else d.dumbbells(a,b)
 elif id in ['machine-chest-press','machine-shoulder-press','dumbbell-shoulder-press','pec-deck','reverse-pec-deck','machine-biceps-curl','machine-triceps-extension']:
  d.bench((147,168),(218,168));d.line([(149,164),(145,85)],width=12)
  if id in ['machine-shoulder-press','dumbbell-shoulder-press']:
   a=front();a=upd(a,nearKnee=(219,185),farKnee=(141,185),nearFoot=(218,224),farFoot=(140,224),nearElbow=(223,108),farElbow=(137,108),nearHand=(227,72),farHand=(133,72))
   b=upd(a,nearElbow=(202,53),farElbow=(158,53),nearHand=(204,20),farHand=(156,20));d.human(a,b,True);d.dumbbells(a,b)
   if id.startswith('machine'):d.line([(118,226),(118,34),(242,34),(242,226)],width=4)
  elif id in ['pec-deck','reverse-pec-deck']:
   a=front();a=upd(a,nearElbow=(241,104),farElbow=(119,104),nearHand=(258,89),farHand=(102,89),nearKnee=(215,190),farKnee=(145,190));b=upd(a,nearElbow=(205,108),farElbow=(155,108),nearHand=(190,111),farHand=(170,111))
   if id=='reverse-pec-deck':a,b=b,a
   d.tower(296);d.human(a,b,True);d.line([a['nearHand'],(290,71)],[b['nearHand'],(290,71)],width=4);d.line([a['farHand'],(72,71)],[b['farHand'],(72,71)],width=4)
  else:
   d.tower();a=pose();b=upd(a,nearElbow=(214,107),nearHand=(274,105),farElbow=(205,105),farHand=(264,103))
   if id=='machine-biceps-curl':
    a=pose(elbow=(220,135),hand=(259,168));b=upd(a,nearHand=(220,99),farHand=(211,97));d.line([(206,131),(260,151)],width=12)
   elif id=='machine-triceps-extension':
    a=pose(elbow=(220,123),hand=(223,84));b=upd(a,nearHand=(259,144),farHand=(250,142));d.line([(209,126),(241,132)],width=12)
   d.human(a,b);d.line([a['nearHand'],(281,119)],[b['nearHand'],(281,119)],width=4)
 elif id=='hanging-knee-raise':
  d.line([(250,232),(250,12)],width=7);d.line([(176,14),(254,14)],width=7)
  a=pose(head=(188,52),neck=(176,72),hip=(172,144),shoulder=(178,76),elbow=(182,46),hand=(184,18),knee=(174,182),foot=(172,218))
  b=pose(head=(188,52),neck=(176,72),hip=(178,140),shoulder=(178,76),elbow=(182,46),hand=(184,18),knee=(218,130),foot=(214,168))
  d.human(a,b)
 elif id in ['lat-pulldown','assisted-pull-up','pull-up']:
  d.line([(98,229),(98,21),(262,21),(262,229)],width=7)
  if id=='lat-pulldown':
   d.bench((146,165),(215,165));d.stack(240,186,150);a=front();a=upd(a,nearElbow=(226,59),farElbow=(134,59),nearHand=(234,27),farHand=(126,27),nearKnee=(215,190),farKnee=(145,190));b=upd(a,nearElbow=(218,130),farElbow=(142,130),nearHand=(205,105),farHand=(155,105));d.human(a,b,True);d.bar((180,27),(180,105),120);d.line([(180,21),(180,27)],[(180,21),(180,105)],width=3)
  else:
   a=front();a=upd(a,head=(180,82),neck=(180,102),nearShoulder=(198,113),farShoulder=(162,113),hip=(180,173),nearHip=(190,173),farHip=(170,173),nearElbow=(226,65),farElbow=(134,65),nearHand=(234,23),farHand=(126,23),nearKnee=(199,205),farKnee=(161,205),nearFoot=(204,227),farFoot=(156,227))
   if True:
    b={k:(v[0],v[1]-42) if k not in ['nearHand','farHand'] else v for k,v in a.items()};b.update(nearElbow=(221,92),farElbow=(139,92))
   if id=='assisted-pull-up':d.box(136,216,88,12);d.shape(lambda q:rect(q[0][0],q[0][1],68,9),[(146,218)],[(146,176)],stroke=MACHINE,fill=PALE,width=3)
   d.human(a,b,True)
 elif id in ['seated-cable-row','machine-row','rowing-ergometer']:
  if id!='rowing-ergometer':d.bench((125,174),(211,174));d.tower()
  a=pose(head=(175,75),neck=(184,98),hip=(153,165),shoulder=(189,112),elbow=(231,126),hand=(264,126),knee=(211,191),foot=(248,216));b=pose(head=(147,69),neck=(158,91),hip=(151,165),shoulder=(165,105),elbow=(140,134),hand=(195,130),knee=(211,191),foot=(248,216))
  if id=='rowing-ergometer':a=pose(head=(190,75),neck=(199,97),hip=(178,165),shoulder=(204,111),elbow=(238,128),hand=(266,137),knee=(216,150),foot=(265,212));b=pose(head=(133,87),neck=(149,104),hip=(128,165),shoulder=(153,114),elbow=(123,142),hand=(183,136),knee=(196,197),foot=(265,212));d.line([(92,179),(285,179)],width=9);d.c((286,175),27,color=PALE)
  end=(268,168) if id=='rowing-ergometer' else (281,146)
  d.human(a,b);d.line([a['nearHand'],end],[b['nearHand'],end],color=MACHINE,width=3)
 elif id=='dumbbell-row':
  d.bench((156,168),(263,168));a=pose(head=(112,84),neck=(129,103),hip=(216,137),shoulder=(146,106),elbow=(151,147),hand=(148,190),knee=(225,181),foot=(215,223));a.update(farElbow=(173,136),farHand=(196,168),farKnee=(189,166),farFoot=(244,172));b=upd(a,nearElbow=(187,112),nearHand=(166,143));d.human(a,b);d.dumbbells(a,b,['near'])
 elif id=='push-up' or id=='plank':
  a=pose(head=(103,137),neck=(124,157),hip=(205,179),shoulder=(132,156),elbow=(139,196),hand=(122,226),knee=(255,205),foot=(292,225));a.update(farElbow=(130,192),farHand=(113,223),farKnee=(247,201),farFoot=(283,222));b=rigid(a,a['nearFoot'],196)
  if id=='plank':a=pose(head=(104,184),neck=(126,190),hip=(208,200),shoulder=(138,193),elbow=(140,224),hand=(110,226),knee=(250,212),foot=(292,225));b=a
  d.line([(81,232),(305,232)],color=LIME,width=7);d.human(a,b)
 elif id in ['lateral-raise','dumbbell-curl','hammer-curl','barbell-curl','triceps-pushdown','face-pull','preacher-curl']:
  if id=='lateral-raise':
   a=front();b=upd(a,nearElbow=(234,91),nearHand=(273,95),farElbow=(126,91),farHand=(87,95));d.human(a,b,True);d.dumbbells(a,b)
  elif id in ['dumbbell-curl','hammer-curl','barbell-curl']:
   a=front()
   if id=='barbell-curl':b=upd(a,nearHand=(214,91),farHand=(146,91));d.human(a,b,True);d.bar((180,159),(180,91),104)
   else:b=upd(a,nearHand=(197,92),farHand=(163,92));d.human(a,b,True);d.ends(a,b) if id=='hammer-curl' else d.dumbbells(a,b)
  else:
   if id!='preacher-curl':d.tower()
   a=pose(hip=(172,154),knee=(174,193),foot=(175,225))
   if id=='triceps-pushdown':a.update(nearElbow=(192,121),nearHand=(225,109),farElbow=(183,119),farHand=(216,107));b=upd(a,nearHand=(199,164),farHand=(190,162));d.line([(281,44),a['nearHand']],[(281,44),b['nearHand']],color=MACHINE,width=3)
   elif id=='face-pull':a.update(nearElbow=(223,100),nearHand=(261,87),farElbow=(214,98),farHand=(252,85));b=upd(a,nearElbow=(183,111),nearHand=(183,72),farElbow=(174,109),farHand=(174,70));d.line([(281,72),a['nearHand']],[(281,72),b['nearHand']],width=3)
   else:
    d.bench((147,168),(202,168));d.line([(190,125),(256,164)],width=13);a=pose(elbow=(219,132),hand=(252,163));b=upd(a,nearHand=(213,94),farHand=(204,92));d.dumbbells(a,b)
   d.human(a,b)
 elif id in ['barbell-squat','smith-squat','hack-squat','dumbbell-lunge','calf-raise','romanian-deadlift','dumbbell-romanian-deadlift','barbell-deadlift','front-squat','goblet-squat','bulgarian-split-squat']:
  a=pose(head=(168,48),neck=(175,70),hip=(180,146),shoulder=(176,85),elbow=(211,104),hand=(194,84),knee=(187,185),foot=(173,225))
  b=pose(head=(183,89),neck=(191,111),hip=(151,179),shoulder=(190,122),elbow=(225,141),hand=(207,122),knee=(219,190),foot=(173,225))
  if id=='dumbbell-lunge':a=pose(head=(162,52),neck=(170,73),hip=(173,147),shoulder=(174,87),elbow=(191,120),hand=(192,157),knee=(217,181),foot=(230,225));a.update(farKnee=(130,187),farFoot=(111,225));b=pose(head=(170,88),neck=(178,109),hip=(180,183),shoulder=(181,123),elbow=(198,155),hand=(199,191),knee=(233,189),foot=(232,225));b.update(farKnee=(130,221),farFoot=(111,225));d.dumbbells(a,b)
  elif id=='calf-raise':
   a=pose(head=(168,46),neck=(175,67),hip=(180,143),shoulder=(176,83),elbow=(203,109),hand=(225,80),knee=(188,183),foot=(186,225));b={k:(v[0],v[1]-11) for k,v in a.items()};d.box(177,228,55,8);d.line([(238,55),(238,231)],width=9)
  elif id=='bulgarian-split-squat':
   d.bench((62,180),(122,180))
   a=pose(head=(162,52),neck=(170,73),hip=(173,147),shoulder=(174,87),elbow=(184,120),hand=(188,152),knee=(205,180),foot=(226,225));a.update(farKnee=(138,183),farFoot=(98,172))
   b=pose(head=(166,84),neck=(173,104),hip=(176,178),shoulder=(177,118),elbow=(186,151),hand=(190,183),knee=(224,188),foot=(226,225));b.update(farKnee=(134,205),farFoot=(98,172));d.dumbbells(a,b)
  elif id=='barbell-deadlift':
   a=pose(head=(232,110),neck=(212,124),hip=(146,172),shoulder=(202,130),elbow=(201,170),hand=(200,210),knee=(190,190),foot=(176,225))
   b=pose(head=(170,48),neck=(176,70),hip=(180,146),shoulder=(177,86),elbow=(183,123),hand=(188,160),knee=(184,186),foot=(176,225));d.plate(a['nearHand'],b['nearHand'],13)
  elif id in ['romanian-deadlift','dumbbell-romanian-deadlift']:a=pose(head=(169,48),neck=(174,70),hip=(180,145),shoulder=(177,86),elbow=(193,126),hand=(195,168),knee=(185,184),foot=(174,225));b=pose(head=(249,108),neck=(230,126),hip=(151,158),shoulder=(216,132),elbow=(218,171),hand=(218,207),knee=(185,190),foot=(174,225));d.plate(a['nearHand'],b['nearHand'],13) if id=='romanian-deadlift' else d.dumbbells(a,b)
  elif id=='smith-squat':d.line([(117,225),(117,24)],width=7);d.line([(268,225),(268,24)],width=7);d.plate(a['nearShoulder'],b['nearShoulder'])
  elif id=='hack-squat':
   a=pose(head=(166,56),neck=(172,78),hip=(196,150),shoulder=(174,90),elbow=(194,98),hand=(186,84),knee=(218,188),foot=(236,226))
   b=pose(head=(185,113),neck=(191,135),hip=(212,197),shoulder=(193,147),elbow=(213,155),hand=(205,141),knee=(256,180),foot=(236,226))
   d.line([(148,40),(212,232)],width=6);d.line([(224,232),(266,214)],width=8)
   d.line([add(a['neck'],(-9,3)),add(a['hip'],(-9,3))],[add(b['neck'],(-9,3)),add(b['hip'],(-9,3))],color=MACHINE,width=11)
   d.c(add(a['nearShoulder'],(4,-9)),6,add(b['nearShoulder'],(4,-9)),MACHINE)
  elif id=='front-squat':d.plate(add(a['nearShoulder'],(13,3)),add(b['nearShoulder'],(13,3)),13)
  elif id=='goblet-squat':d.bell(a['nearHand'],b['nearHand'])
  else:d.plate(a['nearShoulder'],b['nearShoulder'])
  d.human(a,b)
 elif id=='leg-press':
  d.line([(104,108),(164,177)],width=15);d.line([(147,181),(199,181)],width=15);d.line([(170,222),(302,67)],width=6)
  a=pose(head=(114,84),neck=(126,104),hip=(170,169),shoulder=(143,122),elbow=(155,151),hand=(188,175),knee=(221,152),foot=(249,119));b=upd(a,nearKnee=(226,119),nearFoot=(275,75),farKnee=(217,117),farFoot=(266,73));d.line([(234,92),(266,138)],[(260,48),(292,94)],width=12);d.human(a,b)
 elif id in ['leg-extension','seated-leg-curl','hip-abduction']:
  d.bench((143,166),(223,166));d.line([(149,163),(146,88)],width=12)
  if id=='hip-abduction':a=front();a=upd(a,nearKnee=(203,188),farKnee=(157,188),nearFoot=(204,225),farFoot=(156,225));b=upd(a,nearKnee=(244,184),farKnee=(116,184),nearFoot=(244,225),farFoot=(116,225));d.human(a,b,True);d.line([(206,181),(216,171)],[(247,176),(256,165)],width=9);d.line([(154,181),(144,171)],[(113,176),(104,165)],width=9)
  else:
   a=pose(knee=(225,170),foot=(234,224),hand=(204,162),elbow=(205,133));b=upd(a,nearFoot=(273,167),farFoot=(264,165))
   if id=='seated-leg-curl':a,b=b,a
   d.human(a,b);d.c(a['nearFoot'],9,b['nearFoot'],MACHINE);d.line([(221,171),a['nearFoot']],[(221,171),b['nearFoot']],color=MACHINE,width=4)
 elif id=='lying-leg-curl':
  d.bench((90,157),(262,157));a=pose(head=(104,116),neck=(124,133),hip=(202,140),shoulder=(137,134),elbow=(131,159),hand=(98,161),knee=(250,139),foot=(290,145));b=upd(a,nearFoot=(259,91),farFoot=(250,89));d.human(a,b);d.c(a['nearFoot'],10,b['nearFoot'],MACHINE)
 elif id=='hip-thrust':
  d.bench((94,139),(144,139));a=pose(head=(108,101),neck=(125,125),hip=(202,197),shoulder=(136,137),elbow=(175,175),hand=(202,191),knee=(252,177),foot=(260,225));b=upd(a,neck=(125,125),hip=(202,149),nearHip=(202,149),farHip=(193,147),nearHand=(202,143),farHand=(193,141),nearKnee=(254,159),farKnee=(245,157),nearElbow=(172,141),farElbow=(163,139));d.human(a,b);d.plate((202,186),(202,139),13)
 elif id in ['crunch','machine-crunch']:
  if id=='crunch':
   d.line([(73,232),(303,232)],color=LIME,width=7);a=pose(head=(97,191),neck=(117,211),hip=(193,218),shoulder=(129,214),elbow=(122,181),hand=(102,187),knee=(237,176),foot=(272,224));b=upd(a,head=(130,162),neck=(143,183),nearShoulder=(153,193),nearElbow=(154,156),nearHand=(131,163),farElbow=(145,154),farHand=(122,161));d.human(a,b)
  else:
   d.bench((149,170),(216,170));d.tower();a=pose(elbow=(207,112),hand=(214,80));b=pose(head=(210,102),neck=(216,124),hip=(180,161),shoulder=(218,134),elbow=(242,149),hand=(247,118));d.human(a,b);d.line([(279,74),a['nearHand']],[(279,74),b['nearHand']],width=7)
 elif id in ['treadmill','elliptical','stair-climber','exercise-bike']:
  if id=='exercise-bike':
   d.c((139,204),25,color=PALE);d.c((252,204),25,color=PALE);d.line([(139,204),(199,163),(252,204),(139,204)],width=6);d.line([(199,163),(197,143)],width=6);d.line([(251,204),(252,105)],width=6)
   a=pose(head=(208,62),neck=(211,84),hip=(188,143),shoulder=(214,101),elbow=(237,123),hand=(253,105),knee=(226,168),foot=(198,204));a.update(farKnee=(183,183),farFoot=(211,174));b=upd(a,nearKnee=(203,188),nearFoot=(219,182),farKnee=(205,162),farFoot=(186,204));d.human(a,b)
  else:
   d.line([(95,232),(272,232)],width=10);d.line([(267,232),(267,103),(242,98)],width=7)
   if id=='stair-climber':d.line([(131,230),(131,211),(173,211),(173,193),(215,193),(215,175),(257,175)],width=7)
   if id=='elliptical':d.c((151,218),21,color=PALE);d.line([(119,221),(239,221)],width=10)
   a=pose(head=(173,52),neck=(180,74),hip=(180,148),shoulder=(183,89),elbow=(212,110),hand=(242,104),knee=(219,172),foot=(225,216));a.update(farKnee=(147,184),farFoot=(137,225));b=upd(a,nearKnee=(153,182),nearFoot=(139,225),farKnee=(215,170),farFoot=(223,216));d.human(a,b)
 elif id in ['barbell-row','bent-over-reverse-fly']:
  hinge=dict(head=(242,100),neck=(222,112),hip=(151,150),shoulder=(212,118),knee=(182,184),foot=(172,225))
  a=pose(**hinge,elbow=(214,154),hand=(216,192))
  if id=='barbell-row':b=pose(**hinge,elbow=(172,118),hand=(186,152));d.plate(a['nearHand'],b['nearHand'],13)
  else:b=pose(**hinge,elbow=(220,132),hand=(222,122));d.dumbbells(a,b)
  d.human(a,b)
 elif id=='dumbbell-kickback':
  d.bench((156,168),(263,168));a=pose(head=(112,84),neck=(129,103),hip=(216,137),shoulder=(146,106),elbow=(185,121),hand=(182,158),knee=(225,181),foot=(215,223))
  a.update(farElbow=(173,136),farHand=(196,168),farKnee=(189,166),farFoot=(244,172));b=upd(a,nearHand=(219,134));d.human(a,b);d.dumbbells(a,b,['near'])
 elif id=='barbell-overhead-press':
  a=front();a=upd(a,nearElbow=(214,118),farElbow=(146,118),nearHand=(214,88),farHand=(146,88))
  b=upd(a,nearElbow=(206,56),farElbow=(154,56),nearHand=(208,22),farHand=(152,22));d.human(a,b,True);d.bar((180,88),(180,22),124)
 elif id=='dumbbell-shrug':
  a=front();b=upd(a,nearShoulder=(198,82),farShoulder=(162,82),nearElbow=(221,114),farElbow=(139,114),nearHand=(221,150),farHand=(139,150));d.human(a,b,True);d.dumbbells(a,b)
 elif id=='front-raise':
  a=stand();b=upd(a,nearElbow=(210,86),nearHand=(243,84),farElbow=(201,84),farHand=(234,82));d.human(a,b);d.dumbbells(a,b)
 elif id=='cable-fly':
  d.tower(322);d.tower(38);a=front();a=upd(a,nearElbow=(232,98),farElbow=(128,98),nearHand=(262,82),farHand=(98,82))
  b=upd(a,nearElbow=(214,124),farElbow=(146,124),nearHand=(188,140),farHand=(172,140));d.human(a,b,True)
  d.line([a['nearHand'],(322,43)],[b['nearHand'],(322,43)],width=3);d.line([a['farHand'],(38,43)],[b['farHand'],(38,43)],width=3)
 elif id=='cable-lateral-raise':
  d.tower(38);d.c((38,214),8,color=MACHINE);a=front();a=upd(a,nearElbow=(212,124),nearHand=(194,154));b=upd(a,nearElbow=(234,91),nearHand=(273,95))
  d.human(a,b,True);d.line([a['nearHand'],(38,214)],[b['nearHand'],(38,214)],width=3)
 elif id=='cable-curl':
  d.tower();d.c((281,214),7,color=MACHINE);a=pose(hip=(172,154),knee=(174,193),foot=(175,225),elbow=(183,130),hand=(192,162))
  b=upd(a,nearHand=(212,106),farHand=(203,104));d.human(a,b);d.line([a['nearHand'],(281,214)],[b['nearHand'],(281,214)],width=3)
 elif id=='overhead-cable-extension':
  d.tower(82);a=pose(hip=(182,154),knee=(186,193),foot=(178,225),elbow=(196,60),hand=(166,48))
  b=upd(a,nearHand=(214,28),farHand=(205,26));d.human(a,b);d.line([a['nearHand'],(82,43)],[b['nearHand'],(82,43)],width=3)
 elif id=='straight-arm-pulldown':
  d.tower();a=pose(head=(194,54),neck=(188,76),hip=(165,150),shoulder=(190,92),elbow=(220,68),hand=(248,46),knee=(172,190),foot=(165,225))
  b=upd(a,nearElbow=(197,126),nearHand=(200,160),farElbow=(188,124),farHand=(191,158));d.human(a,b);d.line([a['nearHand'],(281,44)],[b['nearHand'],(281,44)],width=3)
 elif id=='cable-crunch':
  d.tower();a=pose(head=(184,83),neck=(180,105),hip=(166,178),shoulder=(182,118),elbow=(210,110),hand=(190,88),knee=(166,222),foot=(122,224))
  b=pose(head=(240,178),neck=(224,160),hip=(166,178),shoulder=(218,166),elbow=(232,192),hand=(242,168),knee=(166,222),foot=(122,224))
  d.human(a,b);d.line([a['nearHand'],(281,44)],[b['nearHand'],(281,44)],width=3)
 elif id=='dip':
  d.line([(128,130),(250,130)],width=9);d.line([(146,134),(146,231)],width=6);d.line([(232,134),(232,231)],width=6)
  a=pose(head=(184,38),neck=(182,60),hip=(178,136),shoulder=(186,70),elbow=(184,101),hand=(190,130),knee=(160,172),foot=(186,194))
  b=pose(head=(196,80),neck=(190,102),hip=(172,172),shoulder=(194,110),elbow=(162,120),hand=(190,130),knee=(154,206),foot=(180,226))
  d.human(a,b)
 elif id=='back-extension':
  d.line([(240,140),(258,120)],width=14);d.line([(288,172),(298,162)],width=10);d.line([(250,132),(296,231)],width=6);d.line([(294,170),(318,231)],width=5)
  b=pose(head=(157,58),neck=(172,72),hip=(228,124),shoulder=(182,81),elbow=(196,96),hand=(186,90),knee=(260,152),foot=(290,180))
  a=pose(head=(211,220),neck=(214,198),hip=(228,124),shoulder=(216,186),elbow=(232,192),hand=(224,178),knee=(260,152),foot=(290,180))
  d.human(a,b)
 elif id=='glute-bridge':
  d.line([(70,232),(300,232)],color=LIME,width=7)
  a=pose(head=(92,212),neck=(114,216),hip=(190,220),shoulder=(126,216),elbow=(152,224),hand=(178,226),knee=(226,186),foot=(252,224))
  b=upd(a,hip=(192,184),nearHip=(192,184),farHip=(183,182),nearKnee=(240,176),farKnee=(231,174));d.human(a,b)
 elif id=='dead-bug':
  d.line([(60,232),(300,232)],color=LIME,width=7)
  a=pose(head=(92,210),neck=(114,216),hip=(190,218),shoulder=(126,216),elbow=(128,184),hand=(130,152),knee=(192,178),foot=(232,180))
  b=upd(a,nearElbow=(96,212),nearHand=(64,208),farKnee=(226,210),farFoot=(266,214));d.human(a,b)
 elif id=='side-plank':
  d.line([(40,232),(320,232)],color=LIME,width=7)
  f=upd(front(),nearKnee=(190,194),farKnee=(174,194),nearFoot=(186,227),farFoot=(174,227))
  a=turn(f,(180,227),-72,(110,-4));fs,ns,nh=a['farShoulder'],a['nearShoulder'],a['nearHip']
  a['farElbow']=(fs[0]+4,224);a['farHand']=(fs[0]-26,226);a['nearElbow']=add(lerp(ns,nh,.45),(4,-16));a['nearHand']=add(lerp(ns,nh,.85),(0,-8))
  d.human(a,a,True)
 elif id=='ab-wheel':
  d.line([(80,232),(330,232)],color=LIME,width=7)
  a=pose(head=(225,103),neck=(210,122),hip=(162,180),shoulder=(204,130),elbow=(206,170),hand=(208,208),knee=(150,222),foot=(110,224))
  b=pose(head=(284,176),neck=(262,182),hip=(190,200),shoulder=(255,184),elbow=(287,196),hand=(318,206),knee=(150,222),foot=(110,224))
  d.human(a,b);d.c(add(a['nearHand'],(0,8)),12,add(b['nearHand'],(0,8)),MACHINE)
 elif id=='russian-twist':
  d.line([(70,232),(290,232)],color=LIME,width=7)
  base=dict(hip=(180,198),nearHip=(190,198),farHip=(170,198),nearKnee=(204,168),farKnee=(156,168),nearFoot=(214,214),farFoot=(146,214))
  a=dict(base,head=(192,106),neck=(188,128),nearShoulder=(205,138),farShoulder=(170,136),nearElbow=(224,160),farElbow=(186,166),nearHand=(232,182),farHand=(222,186))
  b=dict(base,head=(168,106),neck=(172,128),nearShoulder=(190,136),farShoulder=(155,138),nearElbow=(174,166),farElbow=(136,160),nearHand=(138,186),farHand=(128,182))
  d.human(a,b,True);d.dumbbells(a,b,['near'])
 else:raise ValueError(id)
 d.save();generated+=1
manifest={'style':'Boji original vector illustrations','version':4,'viewBox':[0,0,360,250],'periodSeconds':PERIOD,'keyframes':FRAMES,'count':len(CAT),'entries':[{'catalogID':e['id'],'file':e['id']+'.svg','name':e['name']} for e in CAT]}
(OUT/'manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
for p in OUT.glob('*.svg'):ET.parse(p)
print('Generated',generated,'original offline SVGs; catalog contains',len(CAT),'actions')
