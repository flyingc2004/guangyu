local T=import 'LrTasks'
local App=import 'LrApplication'
local D=import 'LrDialogs'
local IO=require 'LibraryIO'
T.startAsyncTask(function()
  local ok,err=T.pcall(function()
    local dir=assert(IO.dir(),'请先打开光屿。')
    local c=App.activeCatalog()
    local lines={}
    for _,src in ipairs(c:getActiveSources()) do
      assert(type(src)~='string' and src:type()=='LrCollection' and not src:isSmartCollection(),'请选择一个或多个普通收藏夹。')
      assert(not (src:getName()..c:getPath()):find('[\r\n\t]'),'此名称暂不支持。')
      lines[#lines+1]=src.localIdentifier..'\t'..c:getPath()..'\t'..src:getName()
    end
    assert(#lines>0,'请在图库左侧选择普通收藏夹。')
    IO.write(dir..'watch-add.tsv',table.concat(lines,'\n'))
    D.message('请在光屿确认关注','将登记所选收藏夹里的原片。后续新增或修改的文件由本机 Qwen4 逐张审核，分类只写入光屿相册。','info')
  end)
  if not ok then D.message('光屿 · 关注收藏夹',tostring(err),'warning') end
end)
