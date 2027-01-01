"""Run only with -D MOCK_CLOUD. No tokens, private images or remote provider."""
from http.server import HTTPServer,BaseHTTPRequestHandler
import json,sys
def data(t,**kwargs):
    return ("event: "+t+"\ndata: "+json.dumps(dict(type=t,**kwargs))+"\n\n").encode()
class Receiver(BaseHTTPRequestHandler):
    def do_GET(self):
        assert self.path.startswith('/v1/models')
        body=b'{"models":[]}'
        self.send_response(200)
        self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        assert not self.headers.get('Authorization')
        raw=self.rfile.read(int(self.headers.get('Content-Length')))
        p=json.loads(raw)
        text=json.dumps(p,ensure_ascii=False)
        print('input images',text.count('data:image/'),'label', 'VISIBLE-CANARY' in text,'tools',[(v.get('type'),v.get('name')) for v in p.get('tools',[])],flush=True)
        assert all(v.get("name") == "message_user" and v.get("type") == "namespace" for v in p.get("tools",[]))
        assert text.count('data:image/')==2 and 'VISIBLE-CANARY' in text
        for key in ['PRIVATE-CANARY','coast.png','peak.png','/Users/','AGENTS-SENTINEL']:
            assert key not in text, key
        edits=dict.fromkeys('ev contrast highlights shadows sat warm fade lowHue lowSat highHue highSat'.split(),0)
        opt=dict(name="fixture",reason="testing",edits=edits)
        reply=json.dumps(dict(gentle=opt,bold=opt,notes="local"))
        if '摄影师本轮要求' in text:
            fmt=p['text']['format']['schema']
            assert set(fmt['properties'])=={'answer','mode','p1','p2'}
            reply=json.dumps(dict(answer="test",mode="select",p1=dict(score=96,decision="pick",reason="动作有力",tags="花卉"),
                                  p2=dict(score=45,decision="hold",reason="前景抢眼",tags="大海")))
        msg=dict(id="msg_1",type="message",role="assistant",status="completed",content=[dict(type="output_text",text=reply,annotations=[])])
        result=data('response.created',response=dict(id='resp_1',object='response',status='in_progress',output=[]))
        result+=data('response.output_item.done',item=msg,output_index=0)
        result+=data('response.completed',response=dict(id='resp_1',status='completed',object='response',output=[msg]))
        self.send_response(200); self.send_header("Content-Type","text/event-stream");self.send_header("Content-Length",str(len(result)))
        self.end_headers();self.wfile.write(result)
HTTPServer(('127.0.0.1',18089),Receiver).serve_forever()
