# 参与 Layer 开发

每项功能或修复都要有对应的 Git 提交。把实现、相关测试和说明放在一起，彼此独立的改动分开提交。提交前用 `git diff --cached` 检查本次改动，避免带入无关文件和本地资料。

## 首次设置

在仓库根目录执行以下命令，启用[提交模板](.gitmessage)和[标题检查](.githooks/commit-msg)。设置仅作用于当前仓库。如果已使用其他 Git 钩子，请保留原配置，在现有的 `commit-msg` 钩子中调用本项目的检查脚本。

```sh
git config --local commit.template .gitmessage
git config --local core.hooksPath .githooks
```

以下命令可单独验证标题，不会创建提交。第一条应通过，第二条应提示修正。

```sh
printf '%s\n' 'feat(画布): 支持多选卡片' | .githooks/commit-msg /dev/stdin
printf '%s\n' '更新一下' | .githooks/commit-msg /dev/stdin
```

## 写提交记录

运行 `git commit` 打开模板。标题遵循 Conventional Commits，用 `类型(范围): 改动摘要` 或 `类型: 改动摘要`。范围可用中文或英文。冒号使用半角，后跟一个空格。

```text
fix(tray): 恢复上次打开的工作夹

切回托盘时会误入暂存区。现在托盘与画布共享选中的工作夹。
验证时切换了两个工作夹，重启后托盘仍显示最后选中的工作夹。
```

| 类型 | 适用改动 |
| --- | --- |
| `feat`、`fix`、`perf` | 功能、缺陷修复、性能优化 |
| `docs`、`test` | 文档、测试 |
| `refactor`、`style` | 重构、代码格式 |
| `build`、`ci`、`chore`、`revert` | 构建、自动化、维护、回退 |

标题后空一行，在正文说明原因、实际变化、验证方法和结果。按改动选择[定向检查](README.md#本地构建)。未验证的部分请写明。存在不兼容改动时使用 `feat(plugin)!: 更新插件数据格式` 这样的标题，并说明迁移方法。

钩子只检查标题，兼容 Git 生成的合并、回退和自动压缩提交。提交 Pull Request 时请注明关联的 Issue，界面改动可附使用示例资料的截图。

## 版本发布

日常提交和合并不会自动发布应用。多个提交可以归入同一版本。只有仓库所有者 `kinrochen` 明确确认版本号和目标提交后，才手动触发[发布流程](docs/发布流程.md)，由流程创建标签并发布 GitHub Release。
