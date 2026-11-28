import math, datetime as dt
def hav(a,b):
    la1,lo1,la2,lo2=map(math.radians,(a[0],a[1],b[0],b[1]))
    h=math.sin((la2-la1)/2)**2+math.cos(la1)*math.cos(la2)*math.sin((lo2-lo1)/2)**2
    return 2*6371*math.asin(min(1,math.sqrt(h)))
o=[]
w=o.append
w("-- 03_seed.sql — тестові (синтетичні) дані. Виконувати після 01_schema.sql і 02_logic.sql.\nSET search_path = uav_plan, public;\n")
w("INSERT INTO uav_models (model_name, manufacturer, category, purpose_class, max_flight_min, max_range_km, max_altitude_m, payload_kg) VALUES")
w("('STR-1 Shard','Навчальний виробник А','fixed_wing','strike',45,30.0,1500,3.00),\n('REC-2 Hawk','Навчальний виробник А','fixed_wing','recon',180,80.0,3000,1.00),\n('DRP-3 Hexa','Навчальний виробник Б','multirotor','drop',25,6.0,400,5.00),\n('FPV-4 Dart','Навчальний виробник Б','multirotor','fpv',20,10.0,500,0.80),\n('ICP-5 Swift','Навчальний виробник В','multirotor','interceptor',15,12.0,1500,0.50),\n('RLY-6 Link','Навчальний виробник В','vtol','relay',120,40.0,2500,2.00);\n")
w("INSERT INTO mission_types (code, name, requires_permit) VALUES\n('STRIKE','Ударне завдання',true),\n('RECON','Розвідувальне завдання',false),\n('DROP','Скидання вантажу',true),\n('FPV','Політ FPV-дрона',false),\n('INTERCEPT','Перехоплення повітряної цілі',true),\n('RELAY','Ретрансляція сигналу',false);\n")
w("-- Сумісність типів завдань і класів БпЛА (M:N)\nINSERT INTO mission_type_classes (mission_type_id, purpose_class) VALUES\n(1,'strike'),(1,'fpv'),(2,'recon'),(2,'fpv'),(3,'drop'),(4,'fpv'),(5,'interceptor'),(5,'fpv'),(6,'relay');\n")
w("INSERT INTO airspace_zones (parent_zone_id, code, name, zone_class, max_altitude_m) VALUES\n(NULL,'UA-REG-N','Регіон навчань (загальний простір)','open',1000),\n(1,'TRN-A','Навчальний полігон А','open',400),\n(1,'TRN-B','Полігон Б (контрольований, потрібна координація)','controlled',300),\n(NULL,'NOFLY-1','Заборонена зона (критична інфраструктура)','prohibited',1),\n(1,'TRN-C','Полігон В (обмежений)','restricted',400),\n(1,'COR-R','Навчальний коридор','open',500);\n")
hours=[212.5,148.0,305.4,87.2,120.0,402.8,260.1,515.3]
w("INSERT INTO uavs (model_id, serial_number, call_sign, status, total_flight_hours, commissioned_on) VALUES")
models=[1,2,3,4,4,5,6,2]
rows=[f"({models[i]},'SN-2026-{1001+i}','{['STR','REC','DRP','FPV','FPV','ICP','RLY','REC'][i]}-{i+1:02d}','active',{hours[i]},'{['2024-03-15','2024-05-20','2023-09-01','2024-01-10','2025-02-12','2022-11-30','2023-06-18','2021-04-05'][i]}')" for i in range(8)]
w(",\n".join(rows)+";\n")
ops=[('Іваненко Олег Петрович','UA-OP-1001','instructor','2028-05-31',True),('Коваль Марина Іванівна','UA-OP-1002','advanced','2027-09-30',True),('Шевченко Андрій Сергійович','UA-OP-1003','advanced','2026-12-15',True),('Мельник Тетяна Олексіївна','UA-OP-1004','basic','2027-03-01',True),('Бондаренко Віктор Михайлович','UA-OP-1005','instructor','2028-01-31',True),('Ткаченко Наталія Василівна','UA-OP-1006','basic','2026-06-30',False)]
w("INSERT INTO operators (full_name, license_number, license_category, license_valid_until, is_active) VALUES")
w(",\n".join(f"('{a}','{b}','{c}','{d}',{str(e).lower()})" for a,b,c,d,e in ops)+";\n")
routes=[(2,'Полігон А — огляд',120,(49.0500,31.2000),[(0,0),(0.010,0.020),(0.022,0.030),(0.030,0.012),(0.012,-0.004)]),
(2,'Полігон А — галсами',150,(49.0300,31.2400),[(0,0),(0,0.030),(0.006,0.030),(0.006,0),(0.012,0),(0.012,0.030)]),
(3,'Полігон Б — маршрут 1',200,(49.2000,30.9000),[(0,0),(0.008,0.015),(0.018,0.021),(0.025,0.035),(0.030,0.050)]),
(5,'Полігон В — маршрут 1',250,(49.2200,31.0500),[(0,0),(0.010,0.012),(0.022,0.016),(0.035,0.020)]),
(6,'Коридор — маршрут 1',300,(49.1000,31.3500),[(0,0),(0.020,0.030),(0.040,0.045),(0.060,0.060)]),
(4,'Заборонена зона — тест',100,(49.3000,31.1000),[(0,0),(0.005,0.008),(0.010,0.004),(0.012,-0.006)]),
(1,'Висотний маршрут — тест',600,(48.9500,31.0000),[(0,0),(0.030,0.025),(0.060,0.040),(0.085,0.020)])]
w("INSERT INTO routes (zone_id, route_name, planned_altitude_m) VALUES")
w(",\n".join(f"({z},'{n}',{a})" for z,n,a,_,_ in routes)+";\n")
w("INSERT INTO route_waypoints (route_id, seq_no, latitude, longitude, altitude_m) VALUES")
wp=[];dist={}
for ri,(z,n,a,(la,lo),pts) in enumerate(routes,1):
    coords=[(round(la+dy,6),round(lo+dx,6)) for dy,dx in pts]
    dist[ri]=sum(hav(coords[i],coords[i+1]) for i in range(len(coords)-1))
    for s,(y,x) in enumerate(coords,1):
        alt=a if 1<s<len(coords) else max(a-40,30)
        wp.append(f"({ri},{s},{y:.6f},{x:.6f},{alt})")
w(",\n".join(wp)+";\n")
zone_of={i+1:r[0] for i,r in enumerate(routes)}; zclass={2:'open',3:'controlled',5:'restricted',6:'open',4:'prohibited',1:'open'}
req_type={1:True,2:False,3:True,4:False,5:True,6:False}
base=dt.datetime(2026,10,1,6,0)
M=[]  # (type,route,uav,op,start,end,final)
CAND={1:[1,4,5],2:[2,8,4],3:[3],4:[4,5],5:[6,4,5],6:[7]}
rt=[1,2,3,4,5]
for i in range(24):
    st=base+dt.timedelta(hours=36*i); du=dt.timedelta(minutes=90+30*(i%4))
    fin='completed'
    if i in (5,17): fin='cancelled'
    elif i in (9,21): fin='failed'
    t=(i%6)+1; cand=CAND[t]; M.append((t,rt[(i*2)%5],cand[(i//6)%len(cand)],(i%5)+1,st,st+du,fin))
cur=dt.datetime(2026,11,14,6,0); M.append((2,1,2,1,cur,cur+dt.timedelta(hours=3),'in_progress'))
fut=[(1,3,1,2,'approved'),(3,5,3,4,'approved'),(2,2,2,5,'approved'),(4,1,4,1,'approved'),(5,4,4,1,'planned'),(6,2,7,2,'planned'),(2,1,2,5,'planned'),(1,5,1,4,'planned')]
for j,(t,r,u,op,f) in enumerate(fut):
    st=dt.datetime(2026,11,16,7,0)+dt.timedelta(hours=40*j); M.append((t,r,u,op,st,st+dt.timedelta(hours=2),f))
f=lambda d:d.strftime("%Y-%m-%d %H:%M+00")
w("INSERT INTO missions (mission_type_id, route_id, uav_id, operator_id, planned_start, planned_end) VALUES")
w(",\n".join(f"({t},{r},{u},{op},'{f(s)}','{f(e)}')" for t,r,u,op,s,e,_ in M)+";\n")
w("-- Дозволи (погодження): чинні для затверджених/виконаних, запит для запланованих, відхилені для скасованих")
P=[]
for idx,(t,r,u,op,s,e,fin) in enumerate(M,1):
    need=req_type[t] or zclass[zone_of[r]] in('controlled','restricted')
    if not need: continue
    vf,vt=f(s-dt.timedelta(hours=1)),f(e+dt.timedelta(hours=1))
    if fin=='planned': P.append(f"({idx},NULL,'{vf}','{vt}','requested')")
    elif fin=='cancelled': P.append(f"({idx},'Координаційний центр (навчальні дані)','{vf}','{vt}','rejected')")
    else: P.append(f"({idx},'Координаційний центр (навчальні дані)','{vf}','{vt}','granted')")
w("INSERT INTO flight_permits (mission_id, issuing_authority, valid_from, valid_to, status) VALUES\n"+",\n".join(P)+";\n")
ids=lambda fl:",".join(str(i) for i,m in enumerate(M,1) if m[6] in fl)
w(f"-- Життєвий цикл завдань\nUPDATE missions SET status='approved' WHERE id IN ({ids(('completed','failed','in_progress','approved'))});")
w(f"UPDATE missions SET status='cancelled' WHERE id IN ({ids(('cancelled',))});")
for i,m in enumerate(M,1):
    if m[6] in('completed','failed','in_progress'): w(f"CALL proc_start_mission({i});")
for i,m in enumerate(M,1):
    t,r,u,op,s,e,fin=m
    if fin in('completed','failed'):
        d=dist[r]; a=routes[r-1][2]
        if fin=='completed':
            out='partial' if i%7==3 else 'success'; ds=d*(0.97 if out=='success' else 0.8); ae=e-dt.timedelta(minutes=10); alt=a+(i%5)-2; note=("Виконано повністю" if out=='success' else "Скорочено через вітер")
        else:
            out='failed' if i%2 else 'aborted'; ds=d*0.35; ae=s+dt.timedelta(minutes=35); alt=a-10; note=("Втрата зв''язку, посадка за протоколом" if out=='failed' else "Політ перервано оператором")
        w(f"CALL proc_complete_mission({i},'{f(s+dt.timedelta(minutes=5))}','{f(ae)}',{ds:.2f},{alt},'{out}','{note}');")
w("\n-- Стан парку після виконання: обслуговування, наземна заборона, списання\nUPDATE uavs SET status='maintenance'    WHERE id=6;\nUPDATE uavs SET status='grounded'       WHERE id=5;\nUPDATE uavs SET status='decommissioned' WHERE id=8;")
w("\nANALYZE;")
open('sql/03_seed.sql','w',encoding='utf-8').write("\n".join(o)+"\n")
print(len(M),{k:sum(1 for m in M if m[6]==k) for k in set(m[6] for m in M)})
