import subprocess,re,statistics,json,sys
DB='uav_perf'
def psql(sql):
    return subprocess.run(['su','postgres','-c',f"psql -X -q -d {DB} -At -c \"SET search_path=uav_plan;\" -c \"{sql}\""],capture_output=True,text=True).stdout
def explain(q):
    r=subprocess.run(['su','postgres','-c',f"psql -X -q -d {DB} -f /tmp/q.sql"],capture_output=True,text=True).stdout
    return r
def run(q,n=6):
    open('/tmp/q.sql','w').write("SET search_path=uav_plan;\nEXPLAIN (ANALYZE, BUFFERS) "+q+";\n")
    times=[];out=None
    for i in range(n):
        o=explain(q)
        t=float(re.search(r'Execution Time: ([\d.]+)',o).group(1)); times.append(t)
        if i==n-1: out=o
    return out,times
Q={'E1':"SELECT mission_code, status FROM missions WHERE planned_start >= '2025-06-01 00:00+00' AND planned_start < '2025-06-02 00:00+00'",
   'E2':"SELECT id, mission_code, planned_start FROM missions WHERE operator_id = 77 ORDER BY planned_start DESC LIMIT 10",
   'E3':"SELECT id, mission_code, planned_start FROM missions WHERE status IN ('planned','approved') ORDER BY planned_start LIMIT 20"}
res={}
def phase(name,qs):
    for k in qs:
        out,t=run(Q[k]); res[f"{k}_{name}"]={'plan':out,'times':t,'median':statistics.median(t[1:]),'first':t[0]}
def sh(sql): subprocess.run(['su','postgres','-c',f"psql -X -q -d {DB} -c \"{sql}\""],capture_output=True,text=True)
phase('before',['E1','E2','E3'])
sh("CREATE INDEX idx_missions_planned_start ON uav_plan.missions(planned_start); ANALYZE uav_plan.missions;")
phase('idx1',['E1','E3'])
sh("CREATE INDEX idx_missions_operator_start ON uav_plan.missions(operator_id, planned_start DESC); ANALYZE uav_plan.missions;")
phase('idx2',['E2'])
sh("CREATE INDEX idx_missions_open_start ON uav_plan.missions(planned_start) WHERE status IN ('planned','approved'); ANALYZE uav_plan.missions;")
phase('idx3',['E3'])
res['sizes']=psql("SELECT indexrelname||' '||pg_size_pretty(pg_relation_size(indexrelid)) FROM pg_stat_user_indexes WHERE schemaname='uav_plan' AND relname='missions' ORDER BY 1")
res['table']=psql("SELECT pg_size_pretty(pg_relation_size('missions'))")
json.dump(res,open('out/perf.json','w'),ensure_ascii=False,indent=1)
for k,v in res.items():
    if isinstance(v,dict): print(k,'first',v['first'],'median',round(v['median'],3))
print(res['sizes'],res['table'])
