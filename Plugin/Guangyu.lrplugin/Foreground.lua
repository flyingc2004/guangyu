local T=import 'LrTasks'
local App=import 'LrApplication'
local F=import 'LrFileUtils'
local P=import 'LrPathUtils'
local IO=require 'LibraryIO'
local Desk=require 'Desk'
local Catalog=require 'Catalog'
local export=require 'ExportProof'
local home=P.getStandardFilePath('home')..'/Library/Application Support/GuangyuStudio/Develop/'
local function read(s)
  local fields={}
  for k,v in s:gmatch('([%w_]+)\t([^\n]+)\n') do fields[k]=v end
  return fields
end
local function send(file,fields)
  local data=''
  for k,v in pairs(fields) do data=data..k..'\t'..tostring(v):gsub('[\t\r\n]',' ')..'\n' end
  IO.write(file,data)
end
local function fileCurrent(req)
  local attrs=F.fileAttributes(req.path)
  return attrs and attrs.fileSize==tonumber(req.bytes) and attrs.fileModificationDate
    and math.abs(attrs.fileModificationDate-tonumber(req.modified))<1.01
end
local function target(dir)
  local s=read(IO.read(dir..'desk.target') or '')
  if IO.valid(s.owner) then return s end
end
local function bind(dir,c)
  local file=dir..'catalog.request'
  local data=IO.read(file)
  if not data then return end
  local req=read(data)
  if not IO.valid(req.id) or not IO.valid(req.owner) then return end
  local out={id=req.id,catalog=c:getPath(),owner=req.owner}
  local ok,why=T.pcall(function()
    Catalog.bind(c,target(dir),req,function()
      return _G.guangyuRunning and IO.dir()==dir and IO.read(file)==data and App.activeCatalog():getPath()==req.catalog
    end)
  end)
  if ok then out.done='yes' else out.error=tostring(why):gsub('^STOP ','') end
  if IO.read(file)==data then send(dir..req.id..'.reply',out);F.delete(file) end
end
local function run(dir,c)
  local file=dir..'desk.request'
  local data=IO.read(file)
  if not data then return end
  local req=read(data)
  if not IO.valid(req.id) or not IO.valid(req.key) or not req.path or req.path:sub(1,1)~='/' then return end
  local out={id=req.id,key=req.key,revision=req.revision,catalog=c:getPath(),kind=req.action,owner=req.owner}
  local function current()
    return _G.guangyuRunning and IO.dir()==dir and IO.read(file)==data
      and App.activeCatalog():getPath()==req.catalog and Catalog.bound(c,target(dir),req)
  end
  local function trace(stage,detail)
    local f=io.open(dir..'events.log','ab')
    if f then f:write(req.id,' ',stage,' ',detail or '','\n');f:close() end
  end
  local function load(key)
    local path=home..key..'.record'
    -- Never lose an intent if the host stopped between the two file moves.
    if F.exists(path..'.tmp') then
      local journal=Desk.decode(IO.read(path..'.tmp'))
      if F.exists(path) then F.delete(path) end
      assert(F.move(path..'.tmp',path),'无法恢复写入记录。')
      return journal
    end
    if F.exists(path) then return Desk.decode(IO.read(path)) end
  end
  local function save(key,j)
    local str=Desk.encode(j)
    assert(#str<4194304,'显影记录过大，无法安全核对。')
    F.createAllDirectories(home)
    IO.write(home..key..'.record',str)
  end
  trace(req.action,req.revision)
  local ok,err=T.pcall(function()
    Desk.run(c,req,{current=current,sleep=T.sleep,fileCurrent=fileCurrent,trace=trace,
      fileAlbum=function(p) Catalog.file(c,p,req,current) end,load=load,save=save,export=function(p,full) export(p,dir,req.id,full) end},out)
  end)
  if not ok then
    local msg=tostring(err):gsub('^%[string ".-"%]:%d+:%s*','')
    if msg:find('STOP ',1,true) or msg:find('与上次核对不同',1,true) or msg:find('已变化',1,true) then out.blocked='yes' end
    out.error=msg:gsub('^STOP ','')
    trace('failed',out.blocked or 'retry')
  else out.done='yes' end
  if IO.read(file)==data then
    send(dir..req.id..'.reply',out)
    F.delete(file)
  end
end
local function start()
  T.startAsyncTask(function()
    local last,stale=nil,0
    while _G.guangyuRunning do
      T.pcall(function()
        local dir=IO.dir()
        if not dir then return end
        local pulse=IO.read(dir..'pulse')
        if not pulse then return end
        local c=App.activeCatalog()
        if last~=pulse then
          last=pulse; stale=0
          send(dir..'desk.ready',{catalog=c:getPath(),version='0.5.0',protocol='4',owner=Catalog.owner(c,target(dir)),
            plugin=_PLUGIN and _PLUGIN.path or '',pulse=pulse})
        end
        if stale<80 and F.exists(dir..'catalog.request') then bind(dir,c);last=nil end
        if stale<80 and F.exists(dir..'desk.request') then run(dir,c) end
        stale=stale+1
      end)
      T.sleep(.24)
    end
  end)
end
return start
