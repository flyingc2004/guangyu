-- Execute the installed worker protocol using only an in-memory host and an original stand-in.
package.path='Plugin/Guangyu.lrplugin/?.lua;'..package.path
local files,dir={},'/bridge/'
local function read(file) return files[file] end
local function write(file,value) files[file]=value end
local ioShim={read=read,write=write,dir=function()return dir end,valid=function(s) return s and #s==36 end}
package.loaded.LibraryIO=ioShim
local c={created=0,edits=0,added=0}
local function photo(id,master,name)
  local p={localIdentifier=id,s={Exposure2012=0,Contrast2012=3,Highlights2012=0,Saturation=0,Shadows2012=0,WhiteBalance='As Shot',
    IncrementalTemperature=0,IncrementalTint=0,SplitToningShadowHue=0,SplitToningShadowSaturation=0,
    SplitToningHighlightHue=0,SplitToningHighlightSaturation=0,ToneCurvePV2012={0,0,255,255},ToneCurveName2012='Linear'}}
  function p:getRawMetadata(k)
    return ({uuid='UUID-'..id,path='/test/image.jpg',isVirtualCopy=id>1,masterPhoto=master,virtualCopies={c.v}})[k]
  end
  function p:getFormattedMetadata(k) if k=='copyName' then return name end end
  function p:getContainedCollections() if c.filed then return {{localIdentifier=42}} end return {} end
  function p:getDevelopSettings() return self.s end
  function p:applyDevelopSettings(t)
    assert(master and id==2);c.edits=c.edits+1;for k,v in pairs(t) do self.s[k]=v end
  end
  return p
end
function c:getPath()return '/test.lrcat' end
function c:findPhotoByPath(path)assert(path=='/test/image.jpg');return self.p end
function c:findPhotoByUuid(id)assert(id=='UUID-2');return self.v end
function c:withWriteAccessDo(_,fn)fn();return 'executed' end
function c:addPhoto()self.p=photo(1);self.added=self.added+1;return self.p end
function c:getTargetPhoto()return self.selected end
function c:getTargetPhotos()return {self.selected} end
function c:setSelectedPhotos(p)self.selected=p end
function c:createVirtualCopies(name)self.created=self.created+1;self.v=photo(2,self.p,name);self.selected=self.v;return {self.v} end
local T={pcall=pcall,startAsyncTask=function(f)f()end,sleep=function()_G.guangyuRunning=false end}
local F={exists=function(p)return read(p)~=nil end,delete=function(p)files[p]=nil end,
  fileAttributes=function()return {fileSize=12,fileModificationDate=488.30}end,createAllDirectories=function() end}
local sdk={LrFileUtils=F,LrTasks=T,LrApplication={activeCatalog=function()return c end},LrPathUtils={getStandardFilePath=function()return '/fake' end}}
function import(k)return sdk[k] end
package.loaded.ExportProof=function(photo,d,id,full)c.full=full;write(d..id..'.jpg',tostring(photo.s.Exposure2012))end
_PLUGIN={path='/test/Guangyu.lrplugin'}
local start=require 'Foreground'
local owner=string.rep('B',36)
local target='catalog\t/test.lrcat\nowner\t'..owner..'\n'
write(dir..'desk.target',target)
function c:getPropertyForPlugin(_,k)return self[k]end
function c:setPropertyForPlugin(_,k,v)self[k]=v end
function c:getAllPhotos()return self.notEmpty and {1} or {} end
function c:createCollectionSet(name)assert(name=='光屿');return self end
local album={localIdentifier=42,isSmartCollection=function()return false end,
  addPhotos=function(_,list)
    assert(#list==1 and list[1]==c.p)
    c.filed=true
  end}
function c:createCollection(name,parent) assert(name=='2026-08-13' and parent==self);return album end
local function bind(n)
  local id=string.format('%036d',n)
  write(dir..'catalog.request','id\t'..id..'\n'..target)
  write(dir..'pulse',id)
  _G.guangyuRunning=true;start()
  return assert(read(dir..id..'.reply'))
end
c.notEmpty=true
assert(bind(60):find('已有照片') and not c.guangyuArchiveID)
c.notEmpty=false
assert(bind(61):find('done\tyes') and c.guangyuArchiveID==owner)
local function run(n,action,extra)
  local id=string.format('%036d',n)
  write(dir..'pulse',id)
  local data='id\t'..id..'\nkey\t'..string.rep('A',36)..'\naction\t'..action..'\ncatalog\t/test.lrcat\npath\t/test/image.jpg\nversion\t1\nmodified\t488\nbytes\t12\nrevision\t'..n..'\n'
  if action=='proof' then
    data=data..'contrast\t0\nhighlights\t0\nshadows\t0\nsat\t0\nfade\t0\nwarm\t0\nlowHue\t0\nlowSat\t0\nhighHue\t0\nhighSat\t0\n'
  end
  write(dir..'desk.request',data..'day\t2026-08-13\nowner\t'..owner..'\n'..(extra or ''))
  _G.guangyuRunning=true;start()
  local r=assert(read(dir..id..'.reply'),'missing reply')
  assert(not read(dir..'desk.request') and r:find('kind\t'..action) and read(dir..'desk.ready'):find('protocol\t4'))
  return r,read(dir..id..'.jpg')
end
c.guangyuArchiveID='foreign'
assert(run(30,'import'):find('blocked\tyes') and c.added==0)
c.guangyuArchiveID=owner
assert(run(1,'import'):find('added\tyes') and c.added==1 and c.filed)
assert(run(2,'base'):find('done\tyes') and c.created==0)
local r,pixel=run(3,'proof','ev\t0.3\n')
assert(r:find('verified\tyes') and pixel=='0.3',r)
local r2,x=run(4,'proof','ev\t0.7\ncopy\t2\n')
assert(r2:find('verified\tyes') and x=='0.7' and c.created==1 and c.edits==2,r2)
local r3=run(5,'proof','ev\t0.7\ncopy\t2\n')
assert(r3:find('verified\tyes') and c.edits==2)
assert(run(13,'finish','copy\t2\n'):find('blocked\tyes'))
local full=run(5,'finish','copy\t2\n')
assert(full:find('full\tyes') and full:find('verified\tyes') and c.full and c.edits==2 and c.created==1,full)
c.v.s.Contrast2012=44
assert(run(5,'finish','copy\t2\n'):find('blocked\tyes'))
assert(run(6,'proof','ev\t1\ncopy\t2\n'):find('blocked\tyes') and c.edits==2)
print('PASS: foreground heartbeat, registration, original preview, 0.3 to 0.7, no replay, explicit blocked response.')
