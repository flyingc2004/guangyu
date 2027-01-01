package.path='Plugin/Guangyu.lrplugin/?.lua;'..package.path
local M=require 'Desk'
local grade=require 'Grade'
local function clone(t) local x={} for k,v in pairs(t) do x[k]=v end return x end
local catalog={all={},selected={},adds=0,created=0,writes=0}
local function photo(path,parent,name)
  local id=#catalog.all+1
  local p={localIdentifier=id,metadata={path=path,masterPhoto=parent,isVirtualCopy=parent~=nil,uuid='PHOTO-'..id,copyName=name},
    s=parent and clone(parent.s) or {Exposure2012=0,Contrast2012=0,Highlights2012=0,Saturation=0,Shadows2012=0,
    WhiteBalance='As Shot',IncrementalTemperature=0,IncrementalTint=0,ToneCurvePV2012={0,0,255,255},ToneCurveName2012='Linear',
    CropTop=.08,MaskGroupBasedCorrections={{Name='test\t人物%\n'}}}}
  function p:getRawMetadata(k)return self.metadata[k]end
  function p:getDevelopSettings()return self.s end
  function p:applyDevelopSettings(patch)
    assert(parent);catalog.writes=catalog.writes+1
    for k,v in pairs(patch)do self.s[k]=v end
    self.s.Timestamp=catalog.writes
  end
  table.insert(catalog.all,p)
  return p
end
function catalog:getPath()return '/isolated' end
function catalog:findPhotoByPath(path) for _,p in ipairs(self.all) do if p.metadata.path==path then return p end end end
function catalog:findPhotoByUuid(uuid)for _,p in ipairs(self.all)do if p.metadata.uuid==uuid then return p end end end
function catalog:withWriteAccessDo(_,f) f();return 'executed' end
function catalog:addPhoto(path) self.adds=self.adds+1;return photo(path) end
function catalog:setSelectedPhotos(p) if not self.hidden then self.selected={p} end end
function catalog:getTargetPhotos() return self.selected end
function catalog:getTargetPhoto() return self.selected[1] end
function catalog:createVirtualCopies(name)
  local p=self.selected[1];assert(#self.selected==1 and not p.metadata.isVirtualCopy)
  local v=photo(p.metadata.path,p,name)
  p.metadata.virtualCopies={v}
  self.selected={v};self.created=self.created+1
  if self.interrupt then self.interrupt=false;error('power loss') end
  return self.selected
end
local disk={}
local env={current=function()return true end,fileCurrent=function()return true end,trace=function()end,
 sleep=function()end,load=function(k) if disk[k] then return M.decode(disk[k]) end end,
 save=function(k,j) disk[k]=M.encode(j) end,export=function(p) if catalog.cut then catalog.cut=false;error('disconnected') end end}
local function request(i,kind,ev)
  local req={id='T'..i,action=kind,key='K'..i,path='/photos/'..i..'.jpg',catalog='/isolated',version='v',ev=ev or 0,
   contrast=0,highlights=0,shadows=0,warm=0,fade=0,lowHue=0,highHue=0,lowSat=0,highSat=0,sat=0}
  local out={}
  M.run(catalog,req,env,out)
  return out
end
for i=1,20 do photo('/photos/'..i..'.jpg') end
for i=1,85 do request(i,'import') end
for i=1,85 do request(i,'import') end
assert(#catalog.all==85 and catalog.adds==65 and catalog.created==0)
for i=1,4 do request(i,'base') end
catalog.hidden=true
assert(not pcall(request,1,'proof',.3) and catalog.created==0)
catalog.hidden=false;catalog.interrupt=true
assert(not pcall(request,1,'proof',.3) and catalog.created==1)
catalog.cut=true
assert(not pcall(request,1,'proof',.3) and catalog.writes==1)
assert(request(1,'proof',.3).verified and catalog.writes==1 and catalog.created==1)
for i=1,10 do request(1,'proof',i*.07) end
local v=catalog.all[86]
assert(v.s.Exposure2012==.7 and catalog.all[1].s.Exposure2012==0 and catalog.created==1)
v.s.Contrast2012=12
local ok,msg=pcall(request,1,'proof',.4)
assert(not ok and msg:find('对比度') and v.s.Contrast2012==12)
request(2,'proof',-.45)
assert(catalog.created==2 and catalog.all[87].s.Exposure2012==-.45)
catalog.all[3].metadata.uuid='changed'
assert(not pcall(request,3,'proof',.3))
catalog.all[4].s.CropTop=.3
assert(not pcall(request,4,'proof',.3))
print('PASS: 85 imports, 20 matches, 65 adds, hidden selection, creation interrupted, proof retry, conflict and isolated recovery.')
