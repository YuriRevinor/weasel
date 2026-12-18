# Weasel fork 协作规则

本文件适用于整个仓库。上游为 `rime/weasel`（`origin`），个人 fork 为 `YuriRevinor/weasel`（`fork`）。操作前用 `git remote -v` 核对仓库地址。

## 上游文档只读

- **禁止修改原作者的文档。** 保护范围包括根目录的 `README.md`、`INSTALL.md`、`CHANGELOG.md`、`LICENSE.txt`，各模块及测试目录的 `ReadMe.txt`，以及上游其他说明、翻译、许可文件和文档资源。此规则同样适用于上游以后新增或移动的文档，不受目录和扩展名限制。
- 不得增删内容、改名、移动、重排、翻译、修正错字、调整编码或换行。不得在上游文档中添加 fork 的链接、徽章、功能介绍、安装步骤或发布记录。批量格式化和自动生成文档时也要排除这些文件。
- 仅在同步上游时接收上游作者自己的文档变更，逐字保留所合并上游提交中的版本。发生冲突时，先辨明来源，将 fork 独有说明单独保存到 `docs/`，确保上游文件与该提交一致。不得因上游删除或改名而自行恢复旧文档。

## fork 文档单独维护

- fork 的功能说明、配置示例、编译安装步骤和变更记录统一放在 `docs/`，入口为 [docs/README.md](docs/README.md)。根目录的 `AGENTS.md` 仅维护本 fork 的协作规则。
- 现有 fork 文档为 `docs/README.md`、`docs/async-http.md`、`docs/async-refresh.md`、`docs/cloud-pinyin.md`、`docs/mark-bar.md` 和 `docs/build-install.md`。配套示例位于 `docs/examples/rime/`。
- 新增或修改定制功能时，同步维护对应的 fork 文档。新主题在 `docs/` 下独立成篇并更新索引，明确标注为 fork 功能。例如，TSF 应用绕过说明应写入 `docs/tsf-bypass.md`，不要写入上游安装指南。
- 需要引用上游行为时链接到上游原文，单独说明 fork 的差异。若上游也使用 `docs/`，按文件来源区分归属。路径冲突时为 fork 文档另选路径并更新 fork 内的引用。

## 提交与推送前检查

1. 用 `git status --short`、`git diff` 和 `git diff --cached` 检查工作区、暂存区及新增文件。只暂存本次任务涉及的文件。
2. 以当前分支实际合入的上游提交为基准。可用 `git merge-base HEAD origin/master` 查找共同祖先，并用合并历史核实。运行 `git diff --name-status <上游提交> HEAD` 检查全部路径，确认没有 fork 对上游文档的修改、删除或重命名。
3. 来源不明时用 `git ls-tree -r <上游提交> -- <路径>` 和 `git log --follow -- <路径>` 核实。未确认归属前按只读处理，不覆盖用户已有改动。
4. 用户要求推送到个人 fork 时，显式指定 `fork` 和目标分支。不要将本地 `master` 的跟踪分支 `origin/master` 当作推送目标。
