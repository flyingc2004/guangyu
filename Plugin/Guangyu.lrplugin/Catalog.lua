-- A fresh catalog is claimed once. Never enumerate a different Lightroom catalog.
local M={}
local token='guangyuArchiveID'
local function check(ok,why) if not ok then error('STOP '..why,0) end end
function M.owner(c,scope)
  if scope and scope.catalog==c:getPath() and scope.owner then
    return c:getPropertyForPlugin(_PLUGIN,token)
  end
end
function M.bound(c,scope,req)
  return scope and req.owner and req.owner==scope.owner and req.catalog==scope.catalog
    and c:getPath()==req.catalog and M.owner(c,scope)==req.owner
end
function M.bind(c,scope,req,current)
  local function matching()
    return scope and scope.owner==req.owner and req.owner and scope.catalog==req.catalog
      and c:getPath()==req.catalog and current()
  end
  check(matching(),'新目录与光屿指定的位置不符。')
  local owner=M.owner(c,scope)
  if owner==req.owner then return end
  check(not owner,'该目录已由另一个图库使用。')
  c:withWriteAccessDo('光屿 · 绑定新图库',function()
    check(matching() and not M.owner(c,scope),'目录状态已变化。')
    check(#c:getAllPhotos()==0,'精修目录已有照片。请选择新建的空目录。')
    c:setPropertyForPlugin(_PLUGIN,token,req.owner)
  end,{timeout=5})
  check(matching() and M.owner(c,scope)==req.owner,'未能核对目录标识。')
end
function M.file(c,p,req,current)
  local day=req.day
  check(day=='undated' or (day and day:match('^%d%d%d%d%-%d%d%-%d%d$')),'拍摄日期不可用。')
  local group,album,added
  -- The SDK makes new collections available only after the write gate closes.
  local function write(fn)
    c:withWriteAccessDo('光屿 · 按拍摄日归档',function()
      check(current(),'已切换目录。')
      fn()
    end,{timeout=5})
  end
  write(function() group=c:createCollectionSet('光屿',nil,true) end)
  assert(group,'无法新建光屿收藏夹集。')
  write(function() album=c:createCollection(day=='undated' and '日期待确认' or day,group,true) end)
  assert(album and not album:isSmartCollection(),'无法新建拍摄日收藏夹。')
  write(function() album:addPhotos({p});added=true end)
  assert(added,'尚未加入拍摄日收藏夹。')
  for _,a in ipairs(p:getContainedCollections()) do
    if a.localIdentifier==album.localIdentifier then return end
  end
  error('尚未核对拍摄日收藏夹。',0)
end
return M
