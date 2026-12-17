"""Reference copy of the iPhone loop arithmetic: a Python port of WeatherFrog/Core/AnimalChoreography.swift,
copied unchanged from the iPhone side on 2026-12-17. Used only by tests/test_batch4.py to check that the web scene matches it."""
import math, json
M=0xFFFFFFFF
def gen_first(state):
    state=(state+0x6D2B79F5)&M; t=state
    t=((t^(t>>15))*(t|1))&M
    t^=(t+(((t^(t>>7))*(t|61))&M))&M
    return (t^(t>>14))/4294967296
def fnv(s):
    h=2166136261
    for ch in s: h=((h^ord(ch))*16777619)&M
    return h
def unit(i,salt): return gen_first(fnv(i) ^ ((salt*7919)&M))
E=18; FOLLOW=0.5; DROP=1.0; EAT=4; SPECIAL=4; SLEEP=10; HOP=0.6
ND={'hop':3.5,'walk':4.5,'run':2.5,'climb':7,'fly':3.5,'slither':5}
SP={'hop':.12,'walk':.10,'run':.22,'climb':.06,'fly':.18,'slither':.09}
REST={'sunny':6,'hot':6,'rainy':7,'stormy':7,'snowy':8,'cold':8,'clearNight':9,'cloudy':0,'foggy':0,'windy':0}
MOODS=list(REST)
def acc(m): return REST[m]!=0
def shift(i): return unit(i,-1)*E
def epi_index(i,t): return math.floor((t-shift(i))/E)
def episode(k,i,move,mood,low,high):
    if k<0: return None
    rest=3+5*unit(i,k*4); start=shift(i)+k*E+rest
    if mood=='clearNight' and k%3==2: return (start,('sleep',),SLEEP)
    pick=unit(i,k*4+1)
    if pick<0.5: return (start,('move',low+(high-low)*unit(i,k*4+2)),ND[move])
    if pick<0.75: return (start,('eat',),EAT)
    return (start,('special',),SPECIAL)
def travel_time(a,b,move): return min(max(abs(b-a)/SP[move],1.2),7)
def spot_action(s,mood): return [SPECIAL,EAT,HOP+SPECIAL][s] if s<3 else (SLEEP if mood=='clearNight' else 0)
def S(x,lift,cell,mir,drop,rest): return dict(x=x,lift=lift,cell=cell,mirrored=mir,drop=drop,resting=rest)
def travelling(fr,to,move,progress,local,duration,drop):
    p=min(max(progress,0),1); e=p*p*(3-2*p); x=fr+(to-fr)*e; lift=0
    if move=='hop': hops=max(1,round(duration*1.5)); lift=0.10*abs(math.sin(math.pi*hops*p))
    elif move=='climb': lift=0.03*(0.5+0.5*math.sin(2*math.pi*1.2*local))
    elif move=='slither': x+=0.006*math.sin(2*math.pi*1.5*local)
    elif move=='fly': lift=0.9*math.sin(math.pi*p)
    frame=int(math.floor(local*3))%2
    return S(min(max(x,0),1),max(lift,0),1 if frame==0 else 2,to<fr,drop,False)
def resting_place(i,move,mood,time,before,home,low,high,after,place):
    k=before-1; stop=max(0,before-40)
    while k>=stop:
        e=episode(k,i,move,mood,low,high)
        if e:
            if after is not None and e[0]<after: return place
            if e[1][0]=='move' and e[0]+e[2]<=time: return e[1][1]
        k-=1
    return place
def natural(i,move,mood,t,home,low,high,after,place):
    k=epi_index(i,t); ha=acc(mood)
    cur=episode(k,i,move,mood,low,high)
    if cur and t>=cur[0] and t<cur[0]+cur[2] and (after is None or cur[0]>=after):
        local=t-cur[0]; drop=local/DROP if ha and local<DROP else None
        a=cur[1]
        if a[0]=='move':
            fr=resting_place(i,move,mood,cur[0],k,home,low,high,after,place)
            return travelling(fr,a[1],move,local/cur[2],local,cur[2],drop)
        x=resting_place(i,move,mood,t,k,home,low,high,after,place)
        return S(x,0,{'eat':3,'special':4,'sleep':5}[a[0]],False,drop,False)
    x=resting_place(i,move,mood,t,k+1,home,low,high,after,place)
    return S(x,0,REST[mood],False,None,True)
def state(i,move,mood,time,cmd,home=0.5,low=0.1,high=0.9):
    t=max(time,0); ha=acc(mood)
    if cmd and t>=cmd['at']:
        st=cmd['at']; fr=state(i,move,mood,st,None,home,low,high)['x']
        tg=min(max(cmd['x'],low),high); tr=travel_time(fr,tg,move); arr=st+tr; fin=arr+spot_action(cmd['spot'],mood)
        drop=(t-st)/DROP if ha and t-st<DROP else None
        if t<arr: return travelling(fr,tg,move,(t-st)/tr,t-st,tr,drop)
        if t<fin:
            since=t-arr; s=cmd['spot']
            if s==0: return S(tg,0,4,False,drop,False)
            if s==1: return S(tg,0,3,False,drop,False)
            if s==2:
                if since<HOP: return S(tg,0.18*math.sin(math.pi*since/HOP),2,False,drop,False)
                return S(tg,0,4,False,drop,False)
            return S(tg,0,5,False,drop,False)
        return natural(i,move,mood,t,home,low,high,fin,tg)
    return natural(i,move,mood,t,home,low,high,None,home)
def member_state(m,mood,time,cmd):
    d=FOLLOW*m['index']
    s=state(m['leader'],m['lmove'],mood,max(time-d,0),cmd,m['home'],m['low'],m['high'])
    s['x']=min(max(s['x']+m['spacing']*m['index'],0),1); return s
def member(i,move='walk',index=0,size=1,leader=None,home=0.4):
    return dict(id=i,move=move,leader=leader or i,lmove=move,index=index,size=size,home=home,low=0.1,high=0.7,spacing=0.12)
