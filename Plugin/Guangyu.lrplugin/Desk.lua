-- One foreground worker. A durable journal belongs to one original in one catalog.
-- Tables from disk are never run as Lua. Only compare stable render settings.
local State=require 'DevelopState'
local Mask=require 'Mask'
local Grade=require 'Grade'
local Bridge=require 'Bridge'
local M={}
local function assertSafe(ok,msg)
  if not ok then error('STOP '..msg,0) end
  return ok
end
local function canonical(v)
  local kind=type(v)
  if kind=='number' then return string.format('%.6f',v) end
  if kind=='string' then return 's'..#v..':'..v end
  if kind~='table' then return tostring(v) end
  local parts={}
  for k,value in pairs(v) do parts[#parts+1]=canonical(k)..'='..canonical(value) end
  table.sort(parts)
  return '{'..table.concat(parts,';')..'}'
end
-- Normalize SDK defaults in exactly the fields the bridge treats as equivalent.
local function snapshot(settings)
  local r={}
  for k,v in pairs(State.snapshot(settings)) do
    if k=='SplitToningShadowHue' or k=='SplitToningHighlightHue' then v=v%360 end
    if k=='Exposure2012' then v=math.floor(v*10000+.5)/10000 end
    if k~='ToneCurveName2012' then r[k]=canonical(v) end
  end
  r.IncrementalTemperature=r.IncrementalTemperature or canonical(0)
  r.IncrementalTint=r.IncrementalTint or canonical(0)
  for _,k in ipairs({'SplitToningShadowHue','SplitToningHighlightHue','SplitToningShadowSaturation','SplitToningHighlightSaturation'}) do
    r[k]=r[k] or canonical(0)
  end
  r.ToneCurvePV2012=r.ToneCurvePV2012 or canonical({0,0,255,255})
  return r
end
local function differs(old,now)
  local bad={}
  for k,v in pairs(old) do if v~=now[k] then bad[#bad+1]=k end end
  for k in pairs(now) do if not old[k] then bad[#bad+1]=k end end
  table.sort(bad)
  return #bad>0 and State.describe(bad) or nil
end
local function guardState(old,now,label)
  local diff=differs(old,now)
  if diff then assertSafe(false,label..'的「'..diff..'」已变化。已保留两边的调整。') end
end
local function escape(s)
  return (s:gsub('%%','%%25'):gsub('\r','%%0D'):gsub('\n','%%0A'):gsub('\t','%%09'))
end
local function decode(s)
  return (s:gsub('%%(%x%x)',function(c)return string.char(tonumber(c,16))end))
end
function M.encode(j)
  local out={}
  for k,v in pairs(j) do
    if type(v)=='table' then
      for field,x in pairs(v) do out[#out+1]=k..'.'..field..'\t'..escape(x) end
    else out[#out+1]=k..'\t'..escape(v) end
  end
  table.sort(out)
  return table.concat(out,'\n')..'\nend\n'
end
function M.decode(s)
  assertSafe(s and s:sub(-5)=='\nend\n','副本记录不完整。')
  local j={}
  for k,x in s:gmatch('([%w_.]+)\t([^\n]*)\n') do
    local p,f=k:match('^(%w+)%.(.+)$')
    if p then j[p]=j[p] or {};j[p][f]=decode(x) else j[k]=decode(x) end
  end
  assertSafe(j.source and j.catalog and j.path and j.version,'缺少原片标识。')
  return j
end
local function uuid(p)
  local s=p and p:getRawMetadata('uuid')
  assertSafe(type(s)=='string' and #s>0,'无法识别照片编号。')
  return s
end
local function validateCopy(v,p,req,j)
  assertSafe(v and v:getRawMetadata('isVirtualCopy') and v:getRawMetadata('path')==req.path and
    uuid(v:getRawMetadata('masterPhoto'))==j.source and uuid(p)==j.source and
    (not j.copy or uuid(v)==j.copy) and (not req.copy or tostring(v.localIdentifier)==req.copy),
    '副本与原片对应不上，已暂停写入。')
end
local function selectOne(c,p,env)
  local function ok()
    local list=c:getTargetPhotos()
    return #list==1 and list[1].localIdentifier==p.localIdentifier and
      c:getTargetPhoto() and c:getTargetPhoto().localIdentifier==p.localIdentifier
  end
  if ok() then return end
  -- Selecting outside the current folder may fail under a view filter. Never clear filters.
  if c.getFolderByPath then
    local folder=c:getFolderByPath(p:getRawMetadata('path'):match('^(.+)/[^/]+$'))
    if folder then c:setActiveSources({folder}); env.sleep(.12) end
  end
  c:setSelectedPhotos(p,{})
  for i=1,5 do if ok() then return end;env.sleep(.1) end
  error('Lightroom 无法单选目标原片，请检查筛选条件后重试。',0)
end
function M.run(c,req,env,out)
  local function current()
    return env.current() and c:getPath()==req.catalog and env.fileCurrent(req)
  end
  assertSafe(current(),'目录不符或原文件发生变化。')
  local j=env.load(req.key)
  if j then
    assertSafe(j.catalog==req.catalog and j.path==req.path and j.version==req.version,'上次记录与原片不一致。')
  else
    assertSafe(req.action=='import' and not req.source and not req.copy,'没有找到原副本记录，请核对。')
  end
  local p=c:findPhotoByPath(req.path)
  if not p then
    assertSafe(not j and req.action=='import' and not req.existing,'原片不在指定 Lightroom 目录中。')
    c:withWriteAccessDo('光屿 · 原位添加',function()
      assertSafe(current(),'原片状态已变化。')
      p=c:findPhotoByPath(req.path)
      if not p then p=c:addPhoto(req.path);out.added='yes' end
    end,{timeout=5})
    assert(p,'Lightroom 正忙，尚未添加原片。')
  end
  assertSafe(not p:getRawMetadata('isVirtualCopy') and p:getRawMetadata('path')==req.path and
    (not req.source or uuid(p)==req.source) and (not j or uuid(p)==j.source),'原片身份已改变。')
  out.source=uuid(p)
  if not j then
    j={catalog=req.catalog,path=req.path,version=req.version,source=out.source}
    env.save(req.key,j)
  end
  if j.copy then out.copy=j.localID end
  if req.action=='import' then
    if env.fileAlbum then env.fileAlbum(p) end
    return
  end
  local base=State.snapshot(p:getDevelopSettings())
  if not j.base then
    assertSafe(req.action=='base','请先取回初修。')
    j.base=snapshot(base);env.save(req.key,j)
  end
  guardState(j.base,snapshot(base),'初修')
  if req.action=='base' then
    env.export(p)
    guardState(j.base,snapshot(p:getDevelopSettings()),'初修')
    assertSafe(current(),'原片已变化。')
    return
  end
  if req.action=='finish' then
    assertSafe(j.copy and req.copy and j.before and not j.target and j.verifiedRevision
      and j.verifiedRevision==req.revision and j.localID==req.copy,'请先确认当前显影版本。')
    local v=c:findPhotoByUuid(j.copy)
    local function verify()
      assertSafe(current(),'原片或目录已变化。')
      validateCopy(v,p,req,j)
      guardState(j.before,snapshot(v:getDevelopSettings()),'副本')
      guardState(j.base,snapshot(p:getDevelopSettings()),'初修')
    end
    verify()
    env.export(v,true)
    verify()
    local size=v:getRawMetadata('croppedDimensions')
    if type(size)=='table' and size.width and size.height then
      out.width=math.floor(size.width+.5);out.height=math.floor(size.height+.5)
    end
    out.full='yes';out.verified='yes'
    env.trace('full-size',out.copy)
    return
  end
  assertSafe(req.action=='proof','无效请求。')
  Mask.validate(req)
  assertSafe(not j.maskPending,'上次蒙版写入未确认，已停止重试。')
  if j.verifiedRevision then j.verifiedRevision=nil;env.save(req.key,j) end
  local copyName='光屿 · 精修 '..req.key
  local s={cat=c,catalogPath=req.catalog,source=p,sourceID=p.localIdentifier,originalPath=req.path,
    base=base,pending={},isCurrent=current,managed=true,copyName=copyName,trace=env.trace}
  local function attach(v)
    validateCopy(v,p,req,j)
    s.copy=v;s.copyID=v.localIdentifier;s.before=State.snapshot(v:getDevelopSettings())
    out.copy=tostring(s.copyID)
    if not j.copy then
      guardState(j.base,snapshot(s.before),'新副本')
      j.copy=uuid(v);j.localID=out.copy;j.before=snapshot(s.before);j.creating=nil
      env.save(req.key,j)
    end
  end
  if j.copy then
    attach(c:findPhotoByUuid(j.copy))
  elseif j.creating then
    local found=nil
    for _,v in ipairs(p:getRawMetadata('virtualCopies') or {}) do
      if (v.getFormattedMetadata and v:getFormattedMetadata('copyName') or v:getRawMetadata('copyName'))==copyName then
        assertSafe(not found,'存在多个同名副本。');found=v
      end
    end
    assertSafe(found,'上次建副本结果不明，已暂停重建。')
    attach(found)
  else
    assertSafe(not req.copy,'副本编号缺失。')
    selectOne(c,p,env)
  end
  s.onCreating=function() j.creating='yes';env.save(req.key,j) end
  s.onCreated=attach
  -- Reconcile a crash between applyDevelopSettings and export. Never transform
  -- the previous result again. A partial or foreign revision cannot be adopted.
  if s.copy then
    local now=snapshot(s.before)
    if j.target and not differs(j.target,now) then
      j.before=now;j.target=nil;env.save(req.key,j)
    elseif j.target and not differs(j.before,now) then
      if j.committed then
        for i=1,6 do
          env.sleep(.1*i)
          s.before=State.snapshot(s.copy:getDevelopSettings());now=snapshot(s.before)
          if not differs(j.target,now) then break end
        end
        if differs(j.target,now) then
          guardState(j.before,now,'副本')
          error('Lightroom 尚未确认上次写入，等待核对。',0)
        end
        j.before=now;j.target=nil;env.save(req.key,j)
      else j.target=nil;env.save(req.key,j) end
    else guardState(j.before,now,'副本') end
  end
  local settings=Grade.settings(base,req,s.before)
  local expected={}
  for k,v in pairs(s.before or base) do expected[k]=v end
  for k,v in pairs(settings) do expected[k]=v end
  local target=snapshot(expected)
  local v=s.copy
  if not v or differs(target,j.before) then
    s.onWrite=function()
      j.target=target;j.committed=nil;env.save(req.key,j)
    end
    s.onCommitted=function() j.committed=req.id;env.save(req.key,j) end
    req.action='save'
    local warning
    v,warning=Bridge.target(s,c,req,env.sleep)
    assert(warning=='','等待 Lightroom 回读「'..warning..'」。')
    guardState(target,snapshot(s.before),'副本')
    j.before=snapshot(s.before);j.target=nil;env.save(req.key,j)
  end
  out.copy=tostring(v.localIdentifier)
  assertSafe(current(),'原片已变化。')
  validateCopy(v,p,req,j)
  guardState(j.before,snapshot(v:getDevelopSettings()),'副本')
  Mask.apply(c,v,req,j,env,current,selectOne,function(allowMask)
    validateCopy(v,p,req,j)
    local now=snapshot(v:getDevelopSettings())
    if allowMask then
      local captured=now.MaskGroupBasedCorrections
      assertSafe(captured and captured~=j.before.MaskGroupBasedCorrections,'尚未读到新的蒙版状态。')
      now.MaskGroupBasedCorrections=j.before.MaskGroupBasedCorrections
      guardState(j.before,now,'副本')
      j.before.MaskGroupBasedCorrections=captured
    else guardState(j.before,now,'副本') end
  end)
  if req.mask then out.mask=j.activeMask;out.maskEV=j.maskEV end
  env.trace('export',out.copy)
  env.export(v)
  assertSafe(current(),'目录或原片已改变。')
  guardState(j.before,snapshot(v:getDevelopSettings()),'副本')
  guardState(j.base,snapshot(p:getDevelopSettings()),'初修')
  j.verifiedRevision=req.revision;env.save(req.key,j)
  out.verified='yes'
  env.trace('verified',out.copy)
end
return M
