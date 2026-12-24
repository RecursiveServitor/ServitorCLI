// Compact only the outgoing copy. Preserve transcript, tool IDs and current evidence.
export function compactReads(messages,threshold=524288,onOmit=()=>{}){
  const calls=new Map(), latest=new Map();
  let turn=0;
  for(const m of messages){
    if(m.role==='assistant'){
      turn++;
      for(const call of m.tool_calls??[]){
        let path;
        try{
          const args=JSON.parse(call.function?.arguments);
          if(args&&typeof args==='object'&&typeof args.path==='string')path=args.path;
        }catch{}
        calls.set(call.id,{turn,name:call.function?.name,path});
      }
    }
    if(m.role!=='tool')continue;
    const call=calls.get(m.tool_call_id);
    if(!['read_file','write_file','replace_text','edit_file'].includes(call?.name))continue;
    let data;
    try{data=JSON.parse(m.content)}catch{continue}
    if(data?.ok===false&&data.error==='stale_revision'&&['edit_file','replace_text','write_file'].includes(call.name)&&call.path&&Object.prototype.hasOwnProperty.call(data,'currentRevision')){
      latest.set(call.path,data.currentRevision);
      continue;
    }
    if(!data?.ok||!data.path||!data.revision)continue;
    latest.set(data.path,data.revision);
    if(call.name==='read_file')call.data=data;
  }
  const large=Buffer.byteLength(JSON.stringify(messages))>threshold;
  return messages.map(m=>{
    if(m.role!=='tool')return m;
    const call=calls.get(m.tool_call_id);
    const data=call?.data;
    if(typeof data?.text!=='string')return m;
    const stale=latest.get(data.path)!==data.revision;
    if(!stale&&(!large||call.turn>turn-2||data.text.length<4096))return m;
    const {text,...meta}=data;
    onOmit(m.tool_call_id);
    return {...m,content:JSON.stringify({...meta,omitted:stale?'Superseded revision. Read current file if needed.':'Earlier read omitted. Use read_file for relevant lines.'})};
  });
}
