local T=import 'LrTasks'
local F=import 'LrFileUtils'
local App=import 'LrApplication'
local Date=import 'LrDate'
local D=import 'LrDialogs'
local IO=require 'LibraryIO'
local B=require 'CullBridge'
local function run()
  local dir=assert(IO.dir(),'请先打开光屿。')
  local stamp=string.format('%.0f',Date.currentTime()*1000)
  local state,manifest=B.begin(App.activeCatalog(),stamp)
  local prefix=dir..'cull-'..stamp
  IO.write(dir..'cull-owner',stamp)
  IO.write(prefix..'.alive','1')
  IO.write(dir..'cull-incoming',manifest)
  local pulse,miss=nil,0
  while IO.dir()==dir and IO.read(dir..'cull-owner')==stamp and miss<60 do
    local now=IO.read(dir..'pulse')
    if pulse~=now then pulse=now;miss=0;IO.write(prefix..'.alive','1') else miss=miss+1 end
    local text=IO.read(prefix..'.request')
    if text then
      F.delete(prefix..'.request')
      local id,body=text:match('^([%x%-]+)\n([%d\n]+)$')
      if IO.valid(id) and IO.read(dir..'cull-owner')==stamp then
        local ids={}
        for row in body:gmatch('%d+') do ids[#ids+1]=row end
        local ok=T.pcall(function() B.select(state,App.activeCatalog(),ids) end)
        IO.write(dir..'cull-'..id..'.result',ok and 'ok' or 'error')
        if ok then
          D.message('光屿已选中 '..#ids..' 张照片','尚未删除。请在所有照片或文件夹中再次核对数量和文件名，再使用 Lightroom 的删除照片命令。','info')
        else
          D.message('选片未核对通过','请勿删除。请检查当前目录、筛选和评分后重新发送。','warning')
        end
      end
    end
    T.sleep(.6)
  end
end
T.startAsyncTask(function()
  local ok,err=T.pcall(run)
  if not ok then D.message('光屿 · 整理所选照片',tostring(err),'warning') end
end)
