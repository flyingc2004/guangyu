package.path='Plugin/Guangyu.lrplugin/?.lua;'..package.path
local function testExport()
  local settings
  local F={createAllDirectories=function()end,delete=function()end,move=function()return true end,exists=function()return true end}
  local export=function(args)
    settings=args.exportSettings
    return {renditions=function()
      return ipairs({{waitForRender=function()return true,'/temp/frame.jpg' end}})
    end}
  end
  function import(k)return ({LrFileUtils=F,LrExportSession=export})[k]end
  local send=require 'ExportProof'
  send({},'/private/test/','proof')
  assert(settings.LR_size_doConstrain and settings.LR_size_maxWidth==2048 and settings.LR_size_maxHeight==2048)
  send({},'/private/test/','finish',true)
  assert(settings.LR_format=='JPEG' and settings.LR_export_colorSpace=='sRGB' and settings.LR_jpeg_quality==1)
  assert(not settings.LR_size_doConstrain and not settings.LR_size_maxHeight and not settings.LR_size_maxWidth)
  assert(settings.LR_reimportExportedPhoto==false and settings.LR_removeLocationMetadata)
  print('PASS separate 2048 proofs and full-size sRGB JPEG, privacy and no Lightroom re-import')
end
local function testMask()
  local M=require 'Mask'
  local v={localIdentifier=77,getRawMetadata=function(self,k) return ({uuid='COPY',isVirtualCopy=true})[k] end}
  local c={getTargetPhoto=function()return v end,getTargetPhotos=function()return {v} end}
  local masks={{ID='manual'}}
  local current='manual'
  local values={manual=.6}
  local writes,creates=0,0
  local D={
    getAllMasks=function()local result={} for i,m in ipairs(masks)do result[i]=m end return result end,
    getSelectedMask=function()return current end,selectMask=function(id)current=id end,
    goToMasking=function()end,
    createNewMask=function(mode,target)
      assert(mode=='aiSelection')
      creates=creates+1;current=target..creates;values[current]=0
      table.insert(masks,{ID=current})
    end,
    getValue=function(k)assert(k=='local_Exposure');return values[current] end,
    setValue=function(k,n)assert(k=='local_Exposure' and current~='manual');writes=writes+1;values[current]=n end}
  local View={getCurrentModuleName=function()return 'develop' end}
  function import(k)return ({LrDevelopController=D,LrApplicationView=View})[k]end
  local j={copy='COPY'}
  local function go(t,n)
    M.apply(c,v,{mask=t,maskEV=n,id='T'},j,{sleep=function()end,save=function()end},
      function()return true end,function()end,function()end)
  end
  go(nil,nil)
  assert(creates==0 and writes==0 and not pcall(go,'sky',.4) and not pcall(go,'background',-1))
  go('background',-.3)
  go('background',-.3)
  assert(creates==1 and writes==1 and values.background1==-.3)
  go('background',-.1)
  go('subject',.4)
  assert(creates==2 and values.background1==0 and values.subject2==.4)
  go(nil,nil)
  assert(values.subject2==0 and values.manual==.6)
  go('subject',.25)
  assert(creates==2 and values.subject2==.25)
  D.getSelectedMask=function()return 'manual' end
  assert(not pcall(go,'subject',.1) and values.manual==.6)
  print('PASS confirmed subject/background only, preserve manual masks, update, neutralize, reuse and block wrong target')
end
testExport()
testMask()
