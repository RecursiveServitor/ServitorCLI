import { Agent } from '@earendil-works/pi-agent-core';
import { createAssistantMessageEventStream, getCurrentSystemPrompt, getCurrentTools } from '@earendil-works/pi-ai';
import { rates, MODEL, MAX_OUTPUT, INPUT_BOUND, ENDPOINT } from '../../lib/verda-request.mjs';

const model={id:MODEL,name:'DeepSeek V4.1 Flash (Verda)',api:'openai-completions',
  provider:'verda',baseUrl:ENDPOINT.replace('/chat/completions',''),input:['text'],
  reasoning:false,contextWindow:INPUT_BOUND,maxTokens:MAX_OUTPUT,
  cost:{input:rates.input/1000,output:rates.output/1000,cacheRead:rates.cached/1000,cacheWrite:rates.input/1000}};
const object=v=>v!==null&&typeof v==='object'&&!Array.isArray(v);
const textBlocks=content=>{
  if (typeof content==='string') return content;
  if (!Array.isArray(content)||content.some(c=>c.type!=='text'||typeof c.text!=='string'))
    throw new Error('Only text messages are supported by this qualification transport');
  return content.map(c=>c.text).join('');
};

export function wireContext(context) {
  const system=getCurrentSystemPrompt(context.messages);
  const messages=system?[{role:'system',content:system}]:[];
  for(const m of context.messages) {
    if(m.role==='system') continue;
    if(m.role==='user') messages.push({role:'user',content:textBlocks(m.content)});
    else if(m.role==='toolResult') messages.push({role:'tool',tool_call_id:m.toolCallId,content:textBlocks(m.content)});
    else if(m.role==='assistant') {
      const content=m.content.filter(c=>c.type==='text').map(c=>c.text).join('');
      const calls=m.content.filter(c=>c.type==='toolCall').map(c=>({
        id:c.id,type:'function',function:{name:c.name,arguments:JSON.stringify(c.arguments)}
      }));
      if(m.content.some(c=>!['text','toolCall'].includes(c.type))) throw new Error('Unsupported assistant content');
      messages.push({role:'assistant',content:content||null,...(calls.length?{tool_calls:calls}:{})});
    } else throw new Error('Unsupported transcript message');
  }
  const tools=getCurrentTools(context.messages).map(t=>({type:'function',
    function:{name:t.name,description:t.description,parameters:t.parameters}}));
  return {messages,tools};
}

function emptyMessage() {
  return {role:'assistant',content:[],api:model.api,provider:model.provider,model:model.id,
    usage:{input:0,output:0,cacheRead:0,cacheWrite:0,totalTokens:0,
      cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}},
    stopReason:'pending',timestamp:Date.now()};
}
// Only a provider finish reason establishes exhaustion. Never parse the
// incomplete answer or execute even apparently well-formed tool calls.
export class OutputExhausted extends Error {
  constructor(){super('Incomplete completion: output limit reached');}
}

export function completionMessage(result,counters,declaredTools,base=emptyMessage()) {
  const c=result.choices?.[0], msg=c?.message;
  if (!msg || msg.role!=='assistant' || !['stop','tool_calls','length'].includes(c.finish_reason))
    throw new Error('Unsupported completion response');
  // Do not execute anything from a truncated response.
  if (c.finish_reason==='length') throw new OutputExhausted();
  const content=[];
  if (typeof msg.content==='string' && msg.content) content.push({type:'text',text:msg.content});
  else if(msg.content!==null&&msg.content!==undefined&&msg.content!=='') throw new Error('Unsupported response content');
  const ids=new Set();
  const calls=msg.tool_calls??[];
  if(!Array.isArray(calls)) throw new Error('Invalid tool call batch');
  if((c.finish_reason==='tool_calls')!==Boolean(calls.length)) throw new Error('Inconsistent tool finish reason');
  const names=new Set(declaredTools.map(t=>t.function.name));
  for(const call of calls) {
    if(call?.type!=='function'||typeof call.id!=='string'||!call.id||ids.has(call.id)||
       !names.has(call.function?.name)||typeof call.function?.arguments!=='string')
      throw new Error('Undeclared or malformed tool call');
    let args;
    try {args=JSON.parse(call.function.arguments);}catch{throw new Error('Malformed tool arguments');}
    if(!object(args)) throw new Error('Tool arguments must be an object');
    ids.add(call.id);
    content.push({type:'toolCall',id:call.id,name:call.function.name,arguments:args});
  }
  if(!content.length) throw new Error('Empty completion');
  const cached=counters.cached_input_tokens??0, input=counters.input_tokens-cached, output=counters.output_tokens;
  return {...base,content,stopReason:calls.length?'toolUse':'stop',
    usage:{input,output,cacheRead:cached,cacheWrite:0,totalTokens:counters.input_tokens+output,
      cost:{input:input*rates.input/1e9,output:output*rates.output/1e9,cacheRead:cached*rates.cached/1e9,cacheWrite:0,total:counters.cost_ceiling_microusd/1e6}}};
}

// Pi owns the agent loop. The custom stream function performs exactly one
// metered completion per model turn, with no built-in Pi provider involved.
export async function runAgent({prompt,systemPrompt,tools=[],transport,maxCalls=10,json=false,onCheckpoint=async()=>{}}) {
  let requests=0, failed=false;
  const seenToolIds=new Set();
  const streamFn=(requested,context,options)=>{
    const stream=createAssistantMessageEventStream();
    const base=emptyMessage();
    void (async()=>{
      try {
        if(failed||requested.id!==MODEL||requests>=maxCalls) throw new Error('Agent request limit reached');
        const wire=wireContext(context);
        requests++;
        const {result,counters}=await transport({...wire,json,signal:options?.signal});
        const final=completionMessage(result,counters,wire.tools,base);
        for (const c of final.content.filter(c=>c.type==='toolCall')) {
          if(seenToolIds.has(c.id)) throw new Error('Repeated tool call ID');
          seenToolIds.add(c.id);
        }
        stream.push({type:'start',partial:base});
        stream.push({type:'done',reason:final.stopReason,message:final});
        stream.end(final);
      } catch(error) {
        failed=true;
        const final={...base,stopReason:options?.signal?.aborted?'aborted':'error',errorMessage:error.message};
        stream.push({type:'error',reason:final.stopReason,error:final});
        stream.end(final);
      }
    })();
    return stream;
  };
  const agent=new Agent({initialState:{model,systemPrompt,tools,thinkingLevel:'off'},
    streamFn,toolExecution:'sequential'});
  agent.subscribe(async event=>{
    // Persist only explicit lifecycle boundaries. No network credentials are
    // stored in messages, tools or model metadata.
    if(['message_end','turn_end','agent_end','tool_execution_end'].includes(event.type))
      await onCheckpoint({event:event.type,requests,messages:agent.state.messages});
  });
  await agent.prompt(prompt);
  await agent.waitForIdle();
  const final=agent.state.messages.at(-1);
  if(failed||final?.role!=='assistant'||final.stopReason!=='stop')
    throw new Error(final?.errorMessage||'Pi agent did not complete successfully');
  const answer=final.content.filter(c=>c.type==='text').map(c=>c.text).join('');
  if(!answer.trim()) throw new Error('Empty final answer');
  return {answer,requests,messages:agent.state.messages};
}
