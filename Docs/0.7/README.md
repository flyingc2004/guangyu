# 光屿 0.7.0 开发与验收计划

**状态　规划中。** 现有 0.6.0 继续使用。第一项实机验证是在 Mac 收到 iPhone 新照片后，光屿只归档这次新增的照片，重启也不重复导入。

## 摄影师看到的变化

1. 在现有「导入」菜单新增「接收 iPhone 新照片」。初始关闭。用户主动开启后才申请照片访问权限，并说明启用时间、保存位置和本地空间占用。
2. 通过 Mac 的系统照片图库接收新增内容，需在 Mac 上开启[同步此 Mac](https://support.apple.com/zh-cn/108782)。光屿不收集 Apple 账户密码。权限不足、尚未同步或关闭此来源时，仍可从文件和 SD 卡导入。
3. 手机照片与相机照片同屏，沿用「全部、AI 推荐、待精修、淘汰、已精修」。导入结束后收起进度，只在等待下载、空间不足或需要操作时显示提示。
4. 停止接收只停止后续导入，已归档资料保留。历史照片通过手动选择导入。系统照片图库还会接收其他设备和 App 保存的图片，无法可靠判定拍摄来源的项目留给用户选择。

## 开发顺序

| 步骤 | 交付 | 最小验证 |
| --- | --- | --- |
| 1　接收变化 | 首次授权后记录起点，启动时补查，运行中处理新增 | 旧照不进入导入队列，退出期间的新照可补齐 |
| 2　原片落盘 | 按日期保存原片和伴随文件，检查重复和中断 | 同一资源重试只出现一次，半份文件不会进入网格 |
| 3　缩略图缓存 | 优先显示可见照片，滚动和重开时复用缓存 | 清除缓存可重建，更换源文件后看不到旧缩略图 |
| 4　接回选片 | 仅对完整入库的新照片安排初审和关键词提取 | 手选、已有草稿、已定稿和正在精修的批次保持不变 |

### 1　接收变化与补查

- 在 [Info.plist](../../Info.plist) 增加照片用途说明。由独立的 PhotoKit 来源模块管理授权和变更，接入 [LibraryWatch.swift](../../App/LibraryWatch.swift) 的启动与暂停逻辑。禁止直接遍历系统照片图库包。
- 首次授权成功时记录启用时间和[图库变更令牌](https://developer.apple.com/documentation/photos/phphotolibrary/currentchangetoken)。首次只建立起点。运行中[监听变化](https://developer.apple.com/documentation/photokit/observing-changes-in-the-photo-library)，重开后[读取上次以来的变化](https://developer.apple.com/documentation/photos/phphotolibrary/fetchpersistentchanges%28since%3A%29)。
- 新增记录用于发现照片，拍摄时间用于决定是否自动导入及归档日期。启用前拍摄、启用后才同步的旧照默认跳过。时间不明的项目等用户确认。截图、录屏和普通视频不进入自动队列。修改已有项目不重复导入。
- 待处理项和新的变更令牌在同一个 SQLite 事务中保存，未完成下载由本地队列重试。令牌过期、切换系统图库或权限范围变化时暂停自动补查，显示可恢复的时间范围，确认后限范围核对。不得自动拉取全部历史。

### 2　归档与防重

- 扩展 [Archive.swift](../../App/Archive.swift)、[LibraryDB.swift](../../App/LibraryDB.swift) 和 [DeskStore.swift](../../App/DeskStore.swift)。沿用单个 SQLite 数据库和串行写入，增加来源、系统图库标识、资源标识、资源角色、导入状态及目标文件的对应关系。迁移前保留一致备份。
- 用 [PhotoKit 资源接口](https://developer.apple.com/documentation/photos/phassetresourcemanager) 获取原始文件。开启「优化 Mac 储存空间」时，仅对本次符合条件的文件请求[从 iCloud 取回原片](https://developer.apple.com/documentation/photos/phassetresourcerequestoptions/isnetworkaccessallowed)。网络失败留在待下载状态，禁止用缩略图替代原片。
- 原片保存在现有光屿图库的 `原片/年/月/日/`。Live Photo 同时保存静态原片和[配对视频](https://developer.apple.com/documentation/photos/phassetresourcetype/pairedvideo)，共用一个图库条目。保留 HEIC、JPEG 和可读取的 ProRAW DNG。已编辑预览不覆盖原片。
- 用资源标识识别重试，跨来源遇到疑似重复时核对文件内容。只凭文件名或拍摄秒数不合并。同名异图使用避让名称。多资源先写入临时位置，完整校验后登记为可浏览，重启时核对临时文件、已落盘文件和导入记录。
- iCloud 删除事件只更新来源状态。已归档本地副本不随之删除。用户在光屿确认清理后保留来源记录，补查时避免再次下载。未完成复制前源文件若已不可取，明确提示，不能显示归档成功。

### 3　缓存与浏览

- 在 [ContactSheet.swift](../../App/ContactSheet.swift) 现有的可见区域加载逻辑上加本地磁盘缓存，按照片身份、文件版本与预览尺寸区分。先显示可见项，再处理附近照片。缓存可限量淘汰，删除缓存不能影响原片、手选或成片。
- 记录同一组样片首次和再次打开的可操作时间、命中缓存数量、额外解码次数和缓存占用。以实际测量对比，不预填速度。目标是未变化的已缓存照片滚回屏幕时不再解码原片。参考 [Photoview 缩略图处理](https://github.com/photoview/photoview/blob/master/api/scanner/scanner_tasks/processing_tasks/process_photo_task.go)。

### 4　初审与隐私

- [Culling.swift](../../App/Culling.swift) 已将同名 MOV 列为伴随文件。对已核对配对关系的 Live Photo，用静态图初审、整组记录手选。清理时列出两份资源，必须单独确认。配对不明或原片已交给 LrC 时保持保护。
- 完整入库后交给 [Gallery.swift](../../App/Gallery.swift) 和 [PhotoSearch.swift](../../App/PhotoSearch.swift)。只对新增且未完成初审的照片排队。默认本机 Qwen4。暂停初审或模型离线时仍可浏览、手选和搜索已有记录。
- 选择 Codex 时不自动发送。只有用户主动发起并逐组确认，才发送勾选的预览。新增照片不加入正在确认的请求，也不改变已冻结的精修名单。
- 本版先采用 PhotoKit。若将来需要独立于系统图库的 NAS 下载，再评估 [icloudpd 单向复制模式](https://icloud-photos-downloader.github.io/icloud_photos_downloader/mode.html)。不同时启用两套自动导入。

## 发布验收

下表均为待执行的测试，使用隔离图库和获准样片。实机验收与模拟验证分开记录。

| 场景 | 预期结果 |
| --- | --- |
| 首次开启，系统图库已有旧照 | 导入零张旧照。拒绝权限后文件导入仍可用 |
| 开启后新增普通照片、Live Photo 和截图各一张 | 网格新增两项，磁盘新增两张原片和一个配对视频。重启不重复，选片与清理按组核对 |
| 手机拍摄后 Mac 断网，光屿退出期间恢复网络 | 原片可取后重开补齐。下载中断可重试，未完成时不初审 |
| 同名异图、重复通知、存储空间不足 | 异图均保留，重复通知无新增。清出空间后可恢复，不覆盖已有文件 |
| 已归档后分别在手机和光屿删除测试副本 | 两边独立。本地再次补查不会让已确认清理的文件重新出现 |
| 撤销授权、令牌失效或切换系统图库 | 自动导入暂停。恢复前不扫描全部历史，不清空已有图库 |
| 滚动、重启、移除缓存、替换测试原片 | 缓存能命中、失效和重建。旧图不串到新文件 |
| 云端确认中或精修中收到新照片 | 原请求与批次不变，未经确认新增上传为零 |
| 升级 0.6.0 测试库后回退 | 核对原片、手选、搜索、草稿和成片。先备份升级后新增资料，回退不覆盖它们 |

[返回版本路线图](../ROADMAP.md)
