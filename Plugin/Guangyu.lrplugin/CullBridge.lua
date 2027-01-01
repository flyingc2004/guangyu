local B={}
function B.protected(p)
  local function meta(k) return p:getRawMetadata(k) end
  return meta('isVirtualCopy') or (meta('rating') or 0)>0 or meta('pickStatus')==1
    or meta('isInStackInFolder') or #(meta('virtualCopies') or {})>0
    or (meta('colorNameForLabel') or 'none')~='none'
end
function B.begin(catalog,stamp)
  assert(catalog:getTargetPhoto(),'请在图库里明确选中照片。')
  local state={catalog=catalog:getPath(), map={}}
  local lines,ignored={},0
  for _,p in ipairs(catalog:getTargetPhotos()) do
    local path=p:getRawMetadata('path')
    local id=tostring(p.localIdentifier)
    if path and path:sub(1,1)=='/' and not path:find('[\t\r\n]') and id:match('^%d+$')
      and not p:getRawMetadata('isVirtualCopy') and p:getRawMetadata('fileFormat')~='VIDEO' then
      local locked=B.protected(p)
      state.map[id]={p=p,path=path,locked=locked}
      lines[#lines+1]=id..'\t'..(locked and '1' or '0')..'\t'..path
    else ignored=ignored+1 end
  end
  assert(#lines>0,'请选中至少一张非虚拟副本的照片。')
  return state,stamp..'\t'..ignored..'\n'..table.concat(lines,'\n')
end
function B.select(state,catalog,ids)
  assert(state.catalog==catalog:getPath(),'目录已更换。')
  local want,rest={},{}
  local first=nil
  for _,id in ipairs(ids) do
    local item=state.map[id]
    assert(item and not item.locked and not want[id] and not B.protected(item.p)
       and tostring(item.p.localIdentifier)==id and item.path==item.p:getRawMetadata('path'),'选片状态已变化。')
    want[id]=true
    if not first then first=item.p else rest[#rest+1]=item.p end
  end
  assert(first,'选择为空。')
  catalog:setSelectedPhotos(first,rest)
  assert(catalog:getTargetPhoto(),'选片已失效。')
  local confirmed=catalog:getTargetPhotos()
  assert(#confirmed==#ids,'请检查筛选器和当前文件夹。')
  for _,p in ipairs(confirmed) do
    local id=tostring(p.localIdentifier)
    assert(want[id],'选片不匹配。')
    want[id]=nil
  end
  assert(not next(want),'未选中全部照片。')
end
return B
