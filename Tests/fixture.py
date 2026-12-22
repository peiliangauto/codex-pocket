import json,sys,sqlite3,pathlib
root=pathlib.Path(sys.argv[1])
root.mkdir(exist_ok=True)
sqlite3.connect(root/'.codex-global-state.sqlite').close()
con=sqlite3.connect(root/'state_5.sqlite')
con.executescript('DROP TABLE IF EXISTS threads;CREATE TABLE threads(id,name,title,first_user_message,cwd,updated_at_ms,updated_at,archived,source,attached_thread_parent_id);')
keys=['12345678-1234-1234-1234-12345678901'+str(i) for i in range(3)]
for i,title in enumerate(['整理发布计划与验收清单','界面设计稿','不可见']):
 con.execute('insert into threads values(?,?,?,?,?,?,?,?,?,?)',(keys[i],title,'','',str(root),1797000000000-i,0,i==1,'vscode' if i<2 else 'subagent',None))
con.commit()
con=sqlite3.connect(root/'thread_history_1.sqlite')
con.executescript('DROP TABLE IF EXISTS thread_items;DROP TABLE IF EXISTS thread_turns; CREATE TABLE thread_items(thread_id TEXT,item_id TEXT,rollout_ordinal INTEGER,created_at_ms INTEGER,item_type TEXT,item_json TEXT);CREATE TABLE thread_turns(thread_id,rollout_ordinal,status);')
for i in range(1,63):
 user=i%2
 obj={'content':[{'type':'text','text':f'问题 {i}'}]} if user else {'text':f'已更新检查清单，准备第 {i//2} 版。'}
 con.execute('insert into thread_items values(?,?,?,?,?,?)',(keys[0],str(i),i,1797000000000+i,'userMessage' if user else 'agentMessage',json.dumps(obj)))
con.execute("insert into thread_turns values(?,1,'inProgress')",(keys[0],))
con.commit()

for mode in ['existing','new','signed-out','mismatch','home-no-route','bad-route','ambiguous-project']:
    directory=root/mode
    directory.mkdir(exist_ok=True)
    con=sqlite3.connect(directory/'.codex-global-state.sqlite')
    con.executescript('DROP TABLE IF EXISTS settings;CREATE TABLE settings(scope TEXT,key TEXT,value TEXT);')
    rows=[
        ('global','electron-renderer-content-owner','signed-out' if mode=='signed-out' else 'work'),
        ('electron-owner-atoms:work','desktop-last-route-v1',('/local/'+keys[0]) if mode=='existing' else {'route':'/' if mode=='new' else '/local/'+keys[1]}),
        ('electron-owner-atoms:signed-out','desktop-last-route-v1','/local/'+keys[0]),
        ('global','electron-owner-value:selected-project:work',{'type':'local','projectId':'p'}),
        ('global','local-projects',{'p':{'rootPaths':[str(root)]},'other':{'rootPaths':[str(root if mode=='ambiguous-project' else directory)]}})
    ]
    if mode in ['home-no-route','ambiguous-project']:rows.pop(1)
    if mode=='bad-route':rows[1]=('electron-owner-atoms:work','desktop-last-route-v1',{})
    con.executemany('INSERT INTO settings VALUES (?,?,?)',[(s,k,json.dumps(v)) for s,k,v in rows])
    con.commit()
    con.close()
