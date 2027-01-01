-- Starts only from Lightroom's menu, while the user has opened the companion.
local T=import 'LrTasks'
local App=import 'LrApplication'
local F=import 'LrFileUtils'
local P=import 'LrPathUtils'
local D=import 'LrDialogs'
local Date=import 'LrDate'
local Bridge=require 'Bridge'
local root=P.getStandardFilePath('home')..'/Library/Application Support/GuangyuStudio/Bridge/'
local function read(file)
  if not F.exists(file) then return nil end
  local ok,data=T.pcall(function() return F.readFile(file) end)
  if ok and type(data)=='string' and #data<32768 then return data end
end
local function write(path,str)
  local temp=path..'.tmp'
  local f=assert(io.open(temp,'wb'),'无法写入光屿的临时目录。')
  assert(f:write(str)); f:close()
  if F.exists(path) then F.delete(path) end
  assert(F.move(temp,path),'无法发布 Lightroom 结果。')
end
local function clean(str)
  return (tostring(str or ''):gsub('[\r\n\t]',' ')):sub(1,600)
end
local function response(path,fields)
  local data=''
  for k,v in pairs(fields) do data=data..k..'\t'..clean(v)..'\n' end
  write(path,data)
end
local function valid(x) return type(x)=='string' and #x==36 and not x:find('[^A-Fa-f0-9%-]') end
local export=require "ExportProof"
local function run(resume)
  local token=read(root..'active')
  assert(valid(token),'请先打开光屿工作台，再从这里发送照片。')
  local dir=root..token..'/'
  local source=Bridge.begin(App.activeCatalog(),resume)
  local stamp=tostring(source.source.localIdentifier)..'-'..string.format('%.0f',Date.currentTime()*1000)
  local function current()
    return read(root..'active')==token and read(dir..'owner')==stamp
  end
  source.isCurrent=current
  assert(not F.exists(dir..'busy'),'正在保存，请稍后再发送。')
  write(dir..'owner',stamp)
  export(source.source,dir,stamp)
  if not current() then return end
  local incoming={id=stamp,name=P.leafName(source.originalPath)}
  if resume then incoming.copy=tostring(source.copyID) end
  response(dir..'incoming',incoming)
  local lastPulse,missed,lastRequest=nil,0,''
  while current() and missed<240 do
    local pulse=read(dir..'pulse')
    if pulse~=lastPulse then missed=0;lastPulse=pulse; write(dir..stamp..'.alive','yes') else missed=missed+1 end
    local filename=dir..stamp..'.request'
    if F.exists(filename) then
      local data=read(filename)
      if data then
        local req={}
        for k,v in data:gmatch('([%w_]+)\t([^\n]+)\n') do req[k]=v end
        if valid(req.id) and lastRequest~=req.id and req.session==stamp and current() then
          lastRequest=req.id
          write(dir..'busy',req.id)
          F.delete(filename)
          local out={id=req.id}
          source.trace=function(stage,detail)
            local f=io.open(dir..'events.log','ab')
            if f then f:write(req.id,' ',stage,' ',detail,'\n'); f:close() end
          end
          local success,msg=T.pcall(function()
            local photo=Bridge.target(source,App.activeCatalog(),req,T.sleep)
            out.copy=tostring(photo.localIdentifier)
            out.saved='yes'
            source.trace('export',out.copy)
            export(photo,dir,req.id)
            -- The export can finish processing values that were absent on the first read.
            out.warning=Bridge.readback(source,App.activeCatalog(),T.sleep)
            out.done='yes'
          end)
          if not success then
            out.error=clean(msg):gsub('^%[string ".-"%]:%d+:%s*','')
            if source.committedID==req.id then out.saved='yes' end
            if source.blocked then out.blocked='yes' end
            if source.copy then out.copy=tostring(source.copy.localIdentifier) end
            if source.attempted then out.attempted='yes' end
          end
          F.delete(dir..'busy')
          if current() then response(dir..req.id..'.result',out) end
        end
      end
    end
    T.sleep(.35)
  end
end
return function(resume)
  T.startAsyncTask(function()
    local ok,msg=T.pcall(function() run(resume) end)
    if not ok then D.message('光屿',clean(msg):gsub('^%[string ".-"%]:%d+:%s*',''),'warning') end
  end)
end
