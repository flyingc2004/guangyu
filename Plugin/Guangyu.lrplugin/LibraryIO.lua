local T=import 'LrTasks'
local F=import 'LrFileUtils'
local P=import 'LrPathUtils'
local M={}
local root=P.getStandardFilePath('home')..'/Library/Application Support/GuangyuStudio/Bridge/'
function M.read(file)
  if not F.exists(file) then return nil end
  local ok,data=T.pcall(function() return F.readFile(file) end)
  if ok and type(data)=='string' and #data<4194304 then return data end
end
function M.valid(s) return s and #s==36 and not s:find('[^A-Fa-f0-9%-]') end
function M.dir()
  local token=M.read(root..'active')
  if M.valid(token) then return root..token..'/' end
end
function M.write(file,data)
  local tmp=file..'.tmp'
  local f=assert(io.open(tmp,'wb'))
  assert(f:write(data));f:close()
  if F.exists(file) then F.delete(file) end
  assert(F.move(tmp,file))
end
return M
