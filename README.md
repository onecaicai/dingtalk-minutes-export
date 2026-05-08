# DingTalk Minutes Export

基于钉钉官方/社区命令行项目 `dingtalk-workspace-cli` 的本地增强版本，主要用于把钉钉中自己录制的 AI 听记下载到本地使用，包括录音音频、转写、笔记、AI 纪要、章节、分析文字、关键词和待办。

## 项目来源

本仓库来源于：

```text
https://github.com/DingTalk-Real-AI/dingtalk-workspace-cli
```

原项目提供 `dws` 命令行工具，用于通过钉钉授权访问通讯录、日程、文档、云盘、AI 听记等能力。本仓库在原项目基础上新增了两个导出脚本：

```text
scripts/download-all-minutes-audio.sh
scripts/archive-all-minutes.sh
```

主要改动集中在钉钉 AI 听记的本地批量归档。原项目代码、许可证和通知文件仍保留在仓库中：

```text
LICENSE
NOTICE
README_zh.md
docs/
skills/
```

## 功能

完整归档脚本 `scripts/archive-all-minutes.sh` 会全量遍历当前账号自己创建或有权限访问的钉钉 AI 听记，并为每条听记生成独立目录。

每条听记会导出：

```text
audio.mp3                 录音音频，实际扩展名按钉钉返回 URL 判断
audio-url.json            音频临时 URL 查询结果
info.json                 听记基础信息
list-item.json            听记列表中的原始条目
summary.json              AI 纪要原始 JSON
ai-summary.md             AI 纪要 Markdown
notes.txt                 从 AI 纪要中提取的“笔记备忘”
analysis.txt              从 AI 纪要中提取的“AI 洞察/分析”
chapters.tsv              从 AI 纪要二级标题提取的章节
transcription.json        完整转写原始 JSON
transcription.tsv         转写文本，包含时间戳、发言人、内容
keywords.json             关键词
todos.json                待办/行动项
mind-graph-status.json    思维导图状态/结果
```

音频专用脚本 `scripts/download-all-minutes-audio.sh` 只下载录音音频，适合只需要媒体文件的场景。

## 输出目录

默认输出到代码根目录的 `download/` 文件夹，不再额外区分 `dingtalk-minutes-full` 这类子目录。

```text
download/
```

完整归档时，每条听记会在 `download/` 下生成一个独立文件夹。文件夹名称使用钉钉听记创建时间，格式为：

```text
YYYYMMDD_HHMMSScc
```

其中 `YYYYMMDD` 是 8 位年月日，`HHMMSScc` 是 8 位时间，`cc` 为百分秒。例如：

```text
download/20260507_15371700/
```

如果同一百分秒内存在多条听记，脚本会自动追加 `_2`、`_3` 以避免覆盖。

只下载音频时，音频文件会直接保存到 `download/` 下，文件名同样使用 `YYYYMMDD_HHMMSScc`。

`download/` 已加入 `.gitignore`，避免把企业听记、录音、转写等敏感数据发布到 GitHub。

## 环境要求

需要本机安装：

```text
Go 1.25+
jq
curl
```

macOS 通常已自带 `curl`。如果缺少 `jq`：

```bash
brew install jq
```

## 安装 dws 和本仓库脚本

如果你正在使用本仓库，先克隆你发布后的仓库地址：

```bash
git clone <your-repo-url>
cd dingtalk-workspace-cli
./scripts/install.sh
```

如果需要从上游重新获取原始项目，来源地址是：

```bash
git clone https://github.com/DingTalk-Real-AI/dingtalk-workspace-cli.git
```

安装后确认：

```bash
dws version
dws doctor
```

如果 `dws` 不在 PATH 中，确认 `~/.local/bin` 是否已加入 PATH。

## 钉钉授权

首次使用前需要登录钉钉：

```bash
dws auth login
```

无浏览器环境可使用设备流：

```bash
dws auth login --device
```

检查授权状态：

```bash
dws auth status --format json
```

正常情况下应看到：

```json
{
  "authenticated": true,
  "token_valid": true
}
```

## 全量导出所有听记内容

运行：

```bash
scripts/archive-all-minutes.sh
```

导出完成后查看：

```bash
find download -maxdepth 2 -type f
```

清单文件：

```text
download/manifest.jsonl
```

失败记录：

```text
download/failures.tsv
```

如果 `failures.tsv` 为空，表示没有失败项。

## 只下载音频

运行：

```bash
scripts/download-all-minutes-audio.sh
```

默认输出：

```text
download/
```

## 指定输出目录

两个脚本都支持把输出目录作为第一个参数传入。

完整归档：

```bash
scripts/archive-all-minutes.sh /path/to/output
```

只下载音频：

```bash
scripts/download-all-minutes-audio.sh /path/to/audio-output
```

## 分页大小

默认每页拉取 50 条听记。可以通过环境变量调整：

```bash
DWS_MINUTES_PAGE_SIZE=20 scripts/archive-all-minutes.sh
```

## 数据权限说明

脚本只能导出当前钉钉账号有权限读取的 AI 听记。

以下情况可能无法获取音频地址：

```text
听记已被删除
A1 无痕模式听记
媒体未准备好
临时存储已过期
当前账号没有读权限
```

无法获取的条目会记录到：

```text
download/failures.tsv
```

## GitHub 发布注意事项

发布前建议检查：

```bash
git status --short
```

不要提交以下内容：

```text
download/
.env
.env.*
credentials*
*.key
*.pem
dws
```

本仓库已经在 `.gitignore` 中忽略 `download/` 和常见凭证文件。由于听记内容可能包含企业内部信息、个人声音、会议纪要和行动项，请确认本地导出的数据不会被误提交。

## 常用排查

检查登录：

```bash
dws auth status --format json
```

检查网络和缓存：

```bash
dws doctor
```

查看当前可用的 AI 听记命令：

```bash
dws minutes --help
dws minutes get --help
dws schema minutes.query_minutes_audio_url --format json
```

手动查询一条听记列表：

```bash
dws minutes list all --max 3 --format json
```

手动获取一条听记转写：

```bash
dws minutes get transcription --id "<taskUuid>" --format json
```

手动获取一条听记 AI 纪要：

```bash
dws minutes get summary --id "<taskUuid>" --format json
```

## 许可证

上游项目使用 Apache License 2.0。请保留原项目的 `LICENSE` 和 `NOTICE` 文件，并在发布时保留项目来源说明。
