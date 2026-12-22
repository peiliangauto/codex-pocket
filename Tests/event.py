import sys,sqlite3,json,uuid,pathlib
root,chat,folder,text=sys.argv[1:5]
photos=json.loads(pathlib.Path(sys.argv[5]).read_text()) if len(sys.argv)>5 else []
root=pathlib.Path(root)
assert root.name=='fixture' and root.parent.name=='.build'
if chat=='new':
    chat=str(uuid.uuid4())
    db=sqlite3.connect(root/'state_5.sqlite')
    db.execute('insert into threads values (?,?,?,?,?,?,?,?,?,?)',(chat,text,'','',folder,1797001000000,0,0,'vscode',None))
    db.commit()
db=sqlite3.connect(root/'thread_history_1.sqlite')
seq=db.execute('select coalesce(max(rollout_ordinal),0)+1 from thread_items where thread_id=?',(chat,)).fetchone()[0]
content=[{'type':'image','url':'data:image/png;base64,'+photo} for photo in photos]
content.append({'type':'text','text':('# Files mentioned by the user:\n\nImage attachment: true\n# My request:\n' if photos else '')+text})
db.execute('insert into thread_items values (?,?,?,?,?,?)',(chat,str(uuid.uuid4()),seq,1797001000000,'userMessage',json.dumps({'content':content})))
if photos:
    db.execute('insert into thread_items values (?,?,?,?,?,?)',(chat,str(uuid.uuid4()),seq+2,1797001000011,'imageGeneration',json.dumps({'status':'completed','result':photos[0]})))
if text=='等待回复':
    db.execute("insert into thread_turns values(?,?,'inProgress')",(chat,seq))
    db.commit()
    sys.exit(0)
db.execute('insert into thread_items values (?,?,?,?,?,?)',(chat,str(uuid.uuid4()),seq+1,1797001000010,'agentMessage',json.dumps({'text':'模拟回复 '+text})))
db.execute("insert into thread_turns values(?,?,'completed')",(chat,seq))
db.commit()
