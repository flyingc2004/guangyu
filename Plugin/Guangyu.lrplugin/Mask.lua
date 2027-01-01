-- Only called on a verified virtual copy after the photographer approves a local preview.
local M={}
local function check(ok,reason) if not ok then error('STOP '..reason,0) end end
local function contains(v,id)
  if type(v)~='table' then return v==id end
  for k,item in pairs(v) do if k==id or contains(item,id) then return true end end
  return false
end
local function size(t)
  local n=0
  for _ in pairs(t) do n=n+1 end
  return n
end
function M.validate(req)
  if not req.mask and not req.maskEV then return end
  check(req.mask=='subject' or req.mask=='background','不支持这个蒙版选区。')
  local n=tonumber(req.maskEV)
  check(n and n>=-.8 and n<=.8 and n~=0,'局部曝光参数不可用。')
end
function M.apply(c,v,req,j,env,current,selectOne,checkpoint)
  M.validate(req)
  local previous=j.activeMask
  local target=req.mask
  local ev=tonumber(req.maskEV)
  check(not j.maskPending,'上次蒙版写入未确认，已暂停重复操作。')
  if target==previous and (not target or ev==tonumber(j.maskEV)) then return end
  local D=import 'LrDevelopController'
  local View=import 'LrApplicationView'
  check(D and D.goToMasking and D.getAllMasks and D.createNewMask and D.selectMask and
    D.getSelectedMask and D.getValue and D.setValue,'当前 Lightroom 不支持局部蒙版。')
  local function identity()
    check(current() and v:getRawMetadata('isVirtualCopy') and v:getRawMetadata('uuid')==j.copy,
      '目标副本已变化。')
  end
  local function selected()
    identity()
    local selected=c:getTargetPhoto()
    check(selected and selected.localIdentifier==v.localIdentifier and #c:getTargetPhotos()==1 and
      View.getCurrentModuleName()=='develop','Lightroom 没有单独选中本次副本，未继续操作。')
  end
  identity()
  selectOne(c,v,env)
  if View.getCurrentModuleName()~='develop' then
    View.switchToModule('develop')
    for i=1,50 do if View.getCurrentModuleName()=='develop' then break end;env.sleep(.1) end
  end
  selected()
  D.goToMasking()
  env.sleep(.3)
  selected()
  local function ensure(id)
    selected()
    check(id and id~='' and D.getSelectedMask()==id and contains(D.getAllMasks(),id),
      '选区编号已改变，已保留已有蒙版。')
  end
  local function choose(id)
    selected()
    check(contains(D.getAllMasks(),id),'原来的光屿选区已经不可用。')
    if D.getSelectedMask()~=id then
      D.selectMask(id)
      env.sleep(.15)
    end
    ensure(id)
  end
  local function setEV(id,value)
    ensure(id)
    check(type(D.getValue('local_Exposure'))=='number','Lightroom 未开放局部曝光。')
    ensure(id)
    D.setValue('local_Exposure',value)
    for i=1,60 do
      env.sleep(.1)
      ensure(id)
      local x=D.getValue('local_Exposure')
      if type(x)=='number' and math.abs(value-x)<.005 then return end
    end
    check(false,'局部曝光未能核对。')
  end
  -- Never edit a mask just because it happened to be the selected one.
  local id=target and j[target..'ID']
  local old=previous and j[previous..'ID']
  if old then choose(old) end
  if id then choose(id) end
  checkpoint(false)
  j.maskPending=req.id
  env.save(req.key,j)
  if target and not id then
    selected()
    local before=D.getAllMasks()
    D.createNewMask('aiSelection',target)
    for i=1,200 do
      env.sleep(.1)
      selected()
      local candidate=D.getSelectedMask()
      local now=D.getAllMasks()
      if type(candidate)=='string' and #candidate>0 and size(now)==size(before)+1
          and not contains(before,candidate) and contains(now,candidate) then
        id=candidate;break
      end
    end
    check(id,'Lightroom 未确认新选区。请检查虚拟副本，避免重复创建。')
    j[target..'ID']=id
    ensure(id)
  end
  if id then setEV(id,ev) end
  if old and target~=previous then
    choose(old)
    setEV(old,0)
  end
  env.sleep(.3)
  selected()
  j.activeMask=target
  j.maskEV=target and tostring(ev) or nil
  checkpoint(true)
  j.maskPending=nil
  env.save(req.key,j)
end
return M
