package.path='Plugin/Guangyu.lrplugin/?.lua;'..package.path
local B=require 'CullBridge'
local function photo(id,prop)
  prop=prop or {}
  prop.path='/test/'..id..'.jpg'
  return {localIdentifier=id,m=prop,getRawMetadata=function(self,k) return self.m[k] end}
end
local one,two,three,v=photo(1),photo(2),photo(3,{rating=5}),photo(4,{isVirtualCopy=true})
local c={getPath=function()return '/test/catalog' end,getTargetPhoto=function(self)return self.items[1] end,
  getTargetPhotos=function(self)assert(self.items[1]);return self.items end,items={},
  setSelectedPhotos=function(self,p,rest) assert(rest[1]~=p); self.items={p,unpack(rest)} end}
assert(not pcall(B.begin,c,'1'))
c.items={one,two,three,v}
local session,text=B.begin(c,'1')
assert(text:find('1\t1\n') and text:find('3\t1\t/test/3.jpg') and not text:find('4.jpg'))
assert(not pcall(B.select,session,c,{'3'}))
assert(not pcall(B.select,session,c,{'4'}))
assert(not pcall(B.select,session,c,{'10'}))
one.m.virtualCopies={v}
assert(not pcall(B.select,session,c,{'1'}))
one.m.virtualCopies={}
B.select(session,c,{'2','1'})
assert(#c.items==2 and c.items[1]==two)
c.setSelectedPhotos=function()end
assert(not pcall(B.select,session,c,{'1'}))
print('PASS Lightroom explicit selection, flags, virtual copies, invalid IDs and readback')
-- Exercise collection registration and startup polling in a simulated catalog.
local seen,files={},{}
local collection={localIdentifier=44,type=function()return 'LrCollection' end,isSmartCollection=function()return false end,
  getName=function()return '我的收藏' end,getPhotos=function() seen[#seen+1]='photos'; return {one,two,v} end}
c.getActiveSources=function()return {collection} end
c.getCollectionByLocalIdentifier=function(_,id)assert(id==44);return collection end
local T={startAsyncTask=function(fn)fn()end,pcall=pcall,sleep=function()_G.guangyuRunning=false end}
local App={activeCatalog=function()return c end}
local D={message=function(_,_,kind)assert(kind~='warning')end}
function import(name) return ({LrTasks=T,LrApplication=App,LrDialogs=D})[name] end
package.loaded.LibraryIO={dir=function()return '/test/' end,read=function(path)return files[path] end,
  write=function(path,value)files[path]=value end,valid=function(x)return #x==36 end}
dofile('Plugin/Guangyu.lrplugin/WatchAdd.lua')
assert(files['/test/watch-add.tsv']=='44\t/test/catalog\t我的收藏')
files['/test/pulse']='1'
dofile('Plugin/Guangyu.lrplugin/WatchInit.lua')
assert(#seen==0)
local uuid=string.rep('D',36)
files['/test/watch.tsv']=uuid..'\t44\t/test/catalog'
dofile('Plugin/Guangyu.lrplugin/WatchInit.lua')
assert(#seen==0 and not files['/test/'..uuid..'.watch'])
files['/test/watch.tsv']=uuid..'\t44\t/other/catalog'
dofile('Plugin/Guangyu.lrplugin/WatchInit.lua')
assert(#seen==0)
local config=dofile('Plugin/Guangyu.lrplugin/Info.lua')
assert(not config.LrLibraryMenuItems and not config.LrExportMenuItems)
print('PASS legacy collection registrations ignored on startup and old import menus retired')
