-- SDK stand-ins used only from Tests/RoundTrip.swift in a private scratch directory.
local home=assert(arg[1])
local sample=assert(arg[2])
local root=home..'/Library/Application Support/GuangyuStudio/Bridge/'
local function read(path) local f=assert(io.open(path,'rb'));local contents=f:read('*a');f:close();return contents end
local function write(path,data) local f=assert(io.open(path,'wb'));assert(f:write(data));f:close() end
local function exists(path) local f=io.open(path,'rb');if f then f:close();return 'file' end end
local cat={count=0,writes=0}
local function shot(id,settings)
  return {localIdentifier=id,getRawMetadata=function(self,k)
    return ({fileFormat='JPEG',path='fake/synthetic.jpg',isVirtualCopy=id==2})[k]
  end,getDevelopSettings=function(self)
    local t={} for k,v in pairs(settings) do t[k]=v end; return t
  end,applyDevelopSettings=function(self,patch)
    assert(id==2);cat.writes=cat.writes+1
    for k,v in pairs(patch) do settings[k]=v end
  end}
end
local orig=shot(1,{Exposure2012=.3,Highlights2012=2,Contrast2012=5,Shadows2012=0,Saturation=0,
  WhiteBalance='As Shot',IncrementalTemperature=0,IncrementalTint=0,
  SplitToningShadowSaturation=0,SplitToningShadowHue=0,SplitToningHighlightSaturation=0,SplitToningHighlightHue=0,
  ToneCurveName2012='Linear',ToneCurvePV2012={0,0,255,255},CropLeft=.2,MaskGroupBasedCorrections={{Name='sky'}}})
cat.selected=orig
function cat:getTargetPhoto() return self.selected end
function cat:getTargetPhotos() return {self.selected} end
function cat:createVirtualCopies()
  assert(self.selected==orig); self.count=self.count+1
  self.selected=shot(2,orig:getDevelopSettings());return {self.selected}
end
function cat:withWriteAccessDo(name,fn) fn() end
local sdk={
 LrApplication={activeCatalog=function()return cat end},
 LrFileUtils={readFile=read,exists=exists,move=os.rename,delete=os.remove,createAllDirectories=function() end},
 LrPathUtils={getStandardFilePath=function(key)assert(key=='home'); return home end,leafName=function(s)return s:match('[^/]+$')end},
 LrDate={currentTime=function()return 812312 end},
 LrTasks={pcall=pcall,startAsyncTask=function(f) f() end,sleep=function()os.execute('/bin/sleep 0.15')end},
 LrDialogs={message=function(_,msg)error(msg)end},
 LrExportSession=function(spec)
    local p=spec.photosToExport[1]
    return {renditions=function()
      local done=false
      return function()
        if done then return nil end;done=true
        return 1,{waitForRender=function()
          local dest=spec.exportSettings.LR_export_destinationPathPrefix..'.test'
          assert(p==cat.selected);write(dest,read(sample))
          if p~=orig then
            local t=p:getDevelopSettings()
            assert(t.CropLeft==.2 and t.MaskGroupBasedCorrections[1].Name=='sky' and orig:getDevelopSettings().Exposure2012==.3)
            write(home..'/stats',table.concat({cat.count,cat.writes,t.Exposure2012,t.Contrast2012,t.Highlights2012,t.Shadows2012},','))
          end
          return true,dest
        end}
      end
    end}
 end
}
function import(key)return assert(sdk[key])end
package.path='Plugin/Guangyu.lrplugin/?.lua;'..package.path
dofile('Plugin/Guangyu.lrplugin/Send.lua')
