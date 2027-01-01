package.path='Plugin/Guangyu.lrplugin/?.lua;'..package.path
local B=require 'Bridge'
local G=require 'Grade'
local function merge(a,b) local r={} for k,v in pairs(a) do r[k]=v end for k,v in pairs(b) do r[k]=v end return r end
local function photo(id,s)
 return {localIdentifier=id,props={path='test.dng',isVirtualCopy=id>1,fileFormat='DNG'},s=s,
  getRawMetadata=function(self,k)return self.props[k]end,getDevelopSettings=function(self)return self.s end,
  applyDevelopSettings=function(self,t)assert(self.localIdentifier~=1); self.s=merge(self.s,t) end}
end
local start={WhiteBalance='As Shot',Temperature=5100,Contrast2012=10,Exposure2012=.3,Highlights2012=15,Shadows2012=-10,Saturation=4,MaskGroupBasedCorrections={{Name='人物'}},CropLeft=.1,ToneCurvePV2012={0,0,64,60,128,128,192,180,255,255},ToneCurveName2012='Custom',SplitToningShadowSaturation=0,SplitToningHighlightSaturation=0,SplitToningHighlightHue=0,SplitToningShadowHue=0}
local orig=photo(1,start)
local cat={selected={orig},created=0,getTargetPhoto=function(self)return self.selected[1]end,getTargetPhotos=function(self)return self.selected end,
 createVirtualCopies=function(self)
   self.created=self.created+1; self.selected={photo(2,merge(self.selected[1].s,{}))};return self.selected
 end,withWriteAccessDo=function(self,name,f) if self.timeout then return end;f()end}
local z={action='save',ev=0,contrast=0,shadows=0,highlights=0,sat=0,warm=0,fade=0,lowHue=0,lowSat=0,highHue=0,highSat=0}
local edit=merge(z,{ev=-.30,contrast=3,warm=15,lowHue=210,lowSat=5,fade=20})
local s=B.begin(cat)
cat.selected={orig,orig}
assert(not pcall(B.begin,cat) and not pcall(B.target,s,cat,edit))
cat.selected={orig}
assert(not pcall(B.target,s,cat,merge(edit,{ev=42})))
orig.s=merge(start,{Exposure2012=1})
assert(not pcall(B.target,s,cat,edit) and cat.created==0)
orig.s=start
cat.timeout=true; assert(not pcall(B.target,s,cat,edit))
cat.timeout=false
local v,bad=B.target(s,cat,edit)
assert(v~=orig and bad=='' and cat.created==1 and v.s.Exposure2012==0 and v.s.Contrast2012==13)
assert(start.Exposure2012==.30 and v.s.CropLeft==.1 and v.s.MaskGroupBasedCorrections[1].Name=='人物')
assert(v.s.SplitToningShadowHue==210)
assert(B.target(s,cat,{action='check'})==v)
assert(B.target(s,cat,z)==v and cat.created==1 and G.same(start,v.s))
v.s=merge(v.s,{Contrast2012=88})
assert(not pcall(B.target,s,cat,edit) and cat.created==1 and v.s.Contrast2012==88)
print('PASS: Lua selection and edit conflicts, invalid inputs, partial failure, copy identity, readback, zero, masks and crop.')
-- First reads are stale and the host normalizes curve names / generated cache metadata.
local current=photo(1,merge(start,{Exposure2012=0}))
cat.selected={current};cat.created=0
local s2=B.begin(cat)
local copy=B.target(s2,cat,merge(z,{id='a',ev=.3}))
local queue,writes=nil,1
function copy:applyDevelopSettings(t) queue=t; writes=writes+1 end
function copy:getDevelopSettings()
  self.s.ToneCurveName2012='Camera '..writes
  self.s.MetadataDate=tostring(math.random())
  return self.s
end
local function settle()
 if queue then copy.s=merge(copy.s,queue);queue=nil end
end
local _,warning=B.target(s2,cat,merge(z,{ev=.7,id='b'}))
assert(warning~='' and s2.pending.Exposure2012==.7)
assert(not pcall(B.target,s2,cat,merge(z,{ev=1,id='late'})) and writes==2 and s2.committedID=='b')
B.target(s2,cat,{action='check'},settle)
assert(copy.s.Exposure2012==.7)
for i=3,10 do B.target(s2,cat,merge(z,{id=tostring(i),ev=i/10}),settle) end
assert(cat.created==1 and writes==10 and copy.s.Exposure2012==1 and current.s.Exposure2012==0)
assert(copy.s.CropLeft==.1 and copy.s.MaskGroupBasedCorrections[1].Name=='人物')
local resumed=B.begin(cat,true)
assert(not pcall(B.target,resumed,cat,z))
B.target(resumed,cat,merge(z,{copy='2',ev=-.25}),settle)
assert(copy.s.Exposure2012==.75 and cat.created==1)
copy.s.Contrast2012=87
local ok,msg=pcall(B.target,resumed,cat,merge(z,{copy='2'}))
assert(not ok and resumed.blocked and msg:find('对比度') and copy.s.Contrast2012==87)
print('PASS: ten saves, delayed read, read-only retry, normalized settings, resume and real conflict.')
