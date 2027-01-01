# 光屿 0.6.0 · 用 Codex 选片

在图库底部点「Qwen4」，切到「Codex · 云端」。这项选择只影响图库。精修有自己的模型开关。重启默认使用本机 Qwen4。

## 用一组照片试选

1. 在「全部」「AI 推荐」或搜索结果里选定范围。也可以先用本机搜索「找几个月前拍的鲜花」。进入 Codex 模式会暂停图库自动初审，未初审的新片可以直接选。
2. 输入「推荐 3 张，保留现场气氛，连拍优先选眼神和动作最自然的瞬间」。留空则按默认要求选片。点「检查发送」。
3. 逐张点预览取消或恢复勾选。每组至多 8 张，需要单独确认。可「跳过本组」，也可勾「本组后结束」。取消本轮会放弃未应用的结果，已经发送的内容无法撤回。
4. 看推荐和淘汰数量变化，点缩略图看大图与建议理由。要收紧范围，可以输入「推荐 2 张」。出现「本机重排」代表复用同一范围内上次已确认照片的评分，不会重发照片。改变审美要求需要重新检查本次发送内容。
5. 只有点「应用」才更新图库标记。新初审的题材词一起进入本地搜索索引。可撤销上一次筛选。只有点击「开始精修」才进入原有精修流程。

在单张大图或双图比较中可以直接问图。此时只讨论当前预览，不会更改标记。手选、精修批次中的照片、已完成项以及被保护的照片不参加图库批量改标。跳过的照片不会因本轮云端结果改变。淘汰仅为标记。

## 哪些数据会发出去

- 每组请求包含已勾选的 JPEG 预览、确认页显示的要求与选片规则，以及结构化返回格式。预览重新编码，长边最多 768 像素，画面中的脸、文字、地点线索仍然可见。请核对手写的要求中是否有隐私信息。
- 光屿不自动附带原文件名、路径、EXIF、其他对话、初审理由或个人偏好。Codex CLI 在临时目录中运行，沿用本机登录，禁用用户配置和外部插件。一次任务可能包含多次底层请求。光屿不会自动重发失败的分组。
- 各组分别看图，最后在本机汇总评分。明确的推荐张数用于本轮已确认的照片，不能保证从未同屏的两张照片间识别所有细微差别。重复保护、可用数量和手选也会影响最终数量。焦点、噪点和肌理需再看大图。
- Qwen4 与 Codex 共用光屿内置的[选片准则](../../Skills/guangyu-photography/SKILL.md)。个人偏好和历史手选仍只供本机使用。切回 Qwen4 后会按原有的暂停设置继续本地初审。

## 值得借鉴的摄影技能

2027 年 1 月 1 日核对 GitHub 公开仓库和技能文件。星数为整个仓库的快照，无法衡量单个技能的审美。下面列出与真实摄影工作直接相关的用法和依赖。本版没有安装这些仓库，也没有让它们读取图库。

| 技能与源码 | 仓库 Stars | 在光屿中值得借鉴的部分 | 使用边界 |
| --- | ---: | --- | --- |
| [Photo Editor](https://github.com/aicodedecode/awesome-muse-skills/blob/main/skills/photo-editor/SKILL.md) | 1,301 | 从曝光和白平衡到调色、修饰和交付，适合拆成修图前后的核对项 | 技能合集。作为摄影提示容易移植，不能单靠文档操作显影软件 |
| [Adobe 批量调色](https://github.com/adobe/skills/blob/main/plugins/creative-cloud/adobe-for-creativity/skills/adobe-batch-edit-photos/SKILL.md) · [人像修饰](https://github.com/adobe/skills/blob/main/plugins/creative-cloud/adobe-for-creativity/skills/adobe-retouch-portraits/SKILL.md) | 354 | 同一组人像先按光线分组，再统一肤色、明暗与风格，检查整组预览 | 官方流程依赖 Adobe 工具和素材上传。私密图库只借鉴方法 |
| [RAW 选片与预设](https://github.com/Automaat/lightroom-mcp/blob/main/skills/raw-photo-lightroom-preset/SKILL.md) · [参考图匹配](https://github.com/Automaat/lightroom-mcp/blob/main/skills/reference-style-matching/SKILL.md) | 339 | 先说清借鉴哪些色调、保留哪些初修，再用代表帧验证，特别适合跨光线套模板 | 执行部分依赖其 MCP 与 LrC 插件。本版沿用光屿已有插件 |
| [Still Image Retouching & Finishing](https://github.com/calesthio/generative-media-skills/blob/main/skills/production/post-production/still-image-retouching-finishing/SKILL.md) | 304 | 区分 RAW 和已显影 JPEG，逐步看肤色、高光纹理、色彩管理与输出 | 与特定后端耦合少。可提炼为两种模型都能用的检查表，印刷打样仍需专门环境 |
| [照片视觉分析与风格蒸馏](https://github.com/liangdabiao/glm-image-skills) | 293 | 参考图拆解成构图、光线、主色及可重复的风格描述 | 档案可以帮助表述审美。生成图的描述不能直接当作 LrC 参数，复用代码前需另核对授权 |
| [摄影选片与精修工作流](https://github.com/luisshytiw-bit/photo-curation-workflow/blob/main/SKILL.md) | 17 | 分开判断成片价值、可修复程度和重复关系，成组选片再看叙事 | 星数较少，方向最贴合选片。图库记录和文件操作继续由光屿负责 |

[Mono Color Skill](https://github.com/yanliudesign/mono-color-skill) 有 3,929 星，擅长单色或双色印刷、半调网点和画册设计。适合做专题版式，日常人像和纪实选片不宜统一套用这种视觉风格。

## 高星工作流技能

| 技能与源码 | 仓库 Stars | 建议用途 |
| --- | ---: | --- |
| [Superpowers · Verification Before Completion](https://github.com/obra/superpowers/blob/main/skills/verification-before-completion/SKILL.md) | 346,680 | 精修交付前核对版本、实际输出文件和尺寸，避免任务返回成功但成片不对 |
| [Anthropic · Skill Creator](https://github.com/anthropics/skills/blob/main/skills/skill-creator/SKILL.md) | 214,120 | 以摄影师手选为对照，盲测不同选片规则，特别关注喜欢的照片被误判淘汰的次数 |
| [Composio · File Organizer](https://github.com/ComposioHQ/awesome-claude-skills/blob/master/file-organizer/SKILL.md) | 82,603 | 重复文件先列清单供核对，避免通用脚本直接移动光屿或 LrC 正在引用的原片 |
| [Planning with Files](https://github.com/OthmanAdi/planning-with-files/blob/master/skills/planning-with-files/SKILL.md) | 约 28,900 | 借鉴批次进度与中断恢复的方法。光屿可用现有 SQLite 记录进度，避免重复存储照片信息 |

## 怎样判断技能有没有帮助

同一组照片先手选，再用相同的要求分别试 Qwen4 和 Codex。给两者相同的候选范围、张数和照片顺序，单独记下错过的关键瞬间、重复入选以及把可修复的照片误判淘汰的情况。评估单条准则时固定模型，只改变这一条。只用愿意发送的照片做云端比较。

## 本版验证范围

隔离测试使用内置样片、临时图库和本机回环模拟服务。覆盖逐组授权、取消、跳过、排除未勾选预览、已使用授权失效、同组数量调整、异常回复、手选保护、事务回滚和关键词撤销。通过实际 Codex CLI 验证选片和调色的请求与解码路径。真实云端登录、模型审美与 LrC 实机显影另行验证。
