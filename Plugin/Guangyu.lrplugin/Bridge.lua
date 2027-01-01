local Grade=require 'Grade'
local State=require 'DevelopState'
local M={}
local function id(p) return p and p.localIdentifier end
local function onlySelected(c,p)
  local s=c:getTargetPhotos()
  return id(c:getTargetPhoto())==id(p) and #s==1 and id(s[1])==id(p)
end
local function read(photo) return State.snapshot(photo:getDevelopSettings()) end
function M.begin(c,resume)
  local p=c:getTargetPhoto()
  assert(p and id(p) and onlySelected(c,p),'请在 Lightroom 中只选中一张待修照片。')
  assert(p:getRawMetadata('fileFormat')~='VIDEO','暂不支持视频。')
  if resume then
    assert(p:getRawMetadata('isVirtualCopy'),'请只选中已有虚拟副本。原片请用「发送当前照片到工作台」。')
  end
  local path=p:getRawMetadata('path')
  assert(path and path~='','无法识别原片路径。')
  local session={cat=c,catalogPath=c.getPath and c:getPath(),source=p,sourceID=id(p),
    base=read(p),originalPath=path,pending={},resume=resume}
  if resume then
    session.copy=p
    session.copyID=id(p)
    session.before=session.base
  end
  return session
end
local function trace(s,stage,detail)
  if s.trace then s.trace(stage,detail or '') end
end
local function conflict(session,what,keys)
  trace(session,'conflict',table.concat(keys,','))
  session.blocked=true
  error(what..'的「'..State.describe(keys)..'」与上次核对不同。请在 Lightroom 检查，或选中该副本后用「光屿 · 继续精修此副本」。',0)
end
local function checkBase(session,c)
  assert(not session.isCurrent or session.isCurrent(),'这次光屿连接已过期，请重新发送。')
  assert(c==session.cat or (session.catalogPath and c:getPath()==session.catalogPath),'Lightroom 已切换目录，请重新发送照片。')
  assert(id(session.source)==session.sourceID and session.source:getRawMetadata('path')==session.originalPath,
    '原片已改变，请重新发送。')
  -- A resumed virtual copy is both the input preview and the writable target.
  -- Its starting settings remain fixed, while its revision advances after saves.
  if not session.resume then
    local changed=State.changed(session.base,read(session.source))
    if #changed>0 then
      session.blocked=true
      error('初修的「'..State.describe(changed)..'」已变化。请重新发送当前照片。',0)
    end
  end
end
local function checkIdentity(s)
  local v=s.copy
  assert(v and id(v)==s.copyID and v:getRawMetadata('isVirtualCopy')
    and v:getRawMetadata('path')==s.originalPath,'目标副本已改变，停止写入。')
end
local function checkTarget(s,c)
  checkBase(s,c)
  checkIdentity(s)
  assert(s.managed or onlySelected(c,s.copy) or onlySelected(c,s.source),'选片已切换。请只选回目标副本或原片。')
  local changed=State.observe(s,read(s.copy))
  if #changed>0 then conflict(s,'副本',changed) end
end

-- Never sleep inside catalog write access. Re-read before and after export,
-- and tolerate only transitions to requested values, even during the wait.
function M.readback(s,c,sleep)
  checkBase(s,c)
  assert(s.written,'没有可核对的副本。')
  local changed
  for i=1,5 do
    checkIdentity(s)
    changed=State.observe(s,read(s.copy))
    trace(s,'read-'..i,table.concat(changed,',')..' '..State.outstanding(s))
    if not sleep or (#changed==0 and not next(s.pending)) or i==5 then break end
    sleep(0.04*i)
    checkBase(s,c)
  end
  if #changed>0 then conflict(s,'副本',changed) end
  s.warning=State.outstanding(s)
  return s.warning
end

function M.target(session,c,req,sleep)
  session.blocked=false
  trace(session,req.action,req.id)
  if session.resume or req.copy then
    assert(session.copyID and tostring(session.copyID)==req.copy,'副本编号不匹配，请用新版光屿重新连接。')
  end
  if req.action=='check' then
    return session.copy,M.readback(session,c,sleep)
  end
  assert(req.action=='save','无效请求。')
  checkBase(session,c)
  if session.written and next(session.pending) then
    local warning=M.readback(session,c,sleep)
    assert(warning=='','上次写入尚待核对，请先等候回读。')
  end
  local p=session.source
  local settings=Grade.settings(session.base,req,session.before)
  if not session.copy then
    assert(not session.attempted,'副本创建结果待确认，请先在 Lightroom 检查。')
    assert(onlySelected(c,p),'请在 Lightroom 中只选中原先发送的那一张照片。')
    if session.onCreating then session.onCreating() end
    assert(onlySelected(c,p),'创建前选片变化，已停止。')
    session.attempted=true
    local new=c:createVirtualCopies(session.copyName or '光屿 · 精修')
    local v=new and new[1]
    assert(v and #new==1 and id(v) and id(v)~=id(p) and v:getRawMetadata('isVirtualCopy')
      and v:getRawMetadata('path')==session.originalPath,'无法确定副本状态，请在 Lightroom 核对。')
    session.copy=v
    session.copyID=id(v)
    session.before=read(v)
    if session.onCreated then session.onCreated(v) end
  end
  checkTarget(session,c)
  local v=session.copy
  local pending
  local status=c:withWriteAccessDo('光屿 · 应用调色',function()
    checkTarget(session,c)
    pending=State.expected(session.before,settings)
    if session.onWrite then session.onWrite() end
    trace(session,'write',req.id)
    local patch={}
    for k in pairs(pending) do patch[k]=settings[k] end
    if patch.ToneCurvePV2012 then patch.ToneCurveName2012=settings.ToneCurveName2012 end
    if next(patch) then v:applyDevelopSettings(patch,'光屿 · 精修') end
  end,{timeout=5})
  assert(pending and (not status or status=='executed'),'Lightroom 正忙，副本尚未写入。')
  session.written=true
  session.pending=pending
  -- If readback or export fails, only a read-only retry should be offered.
  session.committedID=req.id
  if session.onCommitted then session.onCommitted() end
  return v,M.readback(session,c,sleep)
end
return M
