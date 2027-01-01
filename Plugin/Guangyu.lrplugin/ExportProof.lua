local F=import 'LrFileUtils'
local Export=import 'LrExportSession'
return function(photo,dir,name,full)
  local d=dir..name
  F.createAllDirectories(d)
  local settings={
    LR_export_destinationType='specificFolder', LR_export_destinationPathPrefix=d,
    LR_export_useSubfolder=false, LR_collisionHandling='overwrite', LR_format='JPEG',
    LR_jpeg_quality=full and 1 or .96,LR_jpeg_limitSize=false, LR_export_colorSpace='sRGB', LR_size_doConstrain=not full,
    LR_size_units='pixels',LR_size_doNotEnlarge=true, LR_reimportExportedPhoto=false,
    LR_minimizeEmbeddedMetadata=true, LR_removeLocationMetadata=true,
    LR_includeVideoFiles=false,LR_useWatermark=false,LR_renamingTokensOn=false,
    LR_outputSharpeningOn=false
  }
  if not full then
    settings.LR_size_resizeType='longEdge'
    settings.LR_size_maxHeight=2048
    settings.LR_size_maxWidth=2048
  end
  local job=Export{photosToExport={photo},exportSettings=settings}
  for _,r in job:renditions{stopIfCanceled=true} do
    local ok,out=r:waitForRender()
    assert(ok and out and F.exists(out),'Lightroom 无法渲染，请检查原片是否在线。')
    assert(F.move(out,d..'.jpg'),'无法移交渲染结果。')
    F.delete(d)
    return
  end
  error('Lightroom 未返回图像。')
end
