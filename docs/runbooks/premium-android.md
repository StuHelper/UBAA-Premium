# UBAA Premium 的 Android 发布

[增强仓库](https://github.com/StuHelper/UBAA-Premium)只发布 `arm64-v8a` Android APK。应用名为 UBAA Premium，黑金图标只显示 UBAA。正式包 `cn.edu.ubaa.premium`、调试包 `cn.edu.ubaa.premium.debug` 和普通版 `cn.edu.ubaa` 可以同时安装，登录状态和本地数据各自独立。

## 同步上游更新

`origin` 指向[上游仓库](https://github.com/BUAASubnet/UBAA)，`premium` 指向[增强仓库](https://github.com/StuHelper/UBAA-Premium)。两个仓库的同名标签可能指向不同提交，拉取时使用 `--no-tags`。日常开发和同步先进入增强仓库的 `dev`，发布时再把 `main` 快进到已验证的提交。

| 本地分支 | 跟踪分支 | 用途 |
|---|---|---|
| `premium-dev` | `premium/dev` | 日常开发、审核和合入上游更新 |
| `premium-main` | `premium/main` | 只发布已验证的提交 |

### 固定上游快照

以下以 `2.4.0+2401` 为例。确认工作区干净，核对上游提交和版本。每次同步使用新的快照分支和迁移分支。若增强仓库已有该版本的快照，直接使用该快照，不随 `origin/dev` 的更新移动它。

```bash
git status --short --branch
git fetch --no-tags origin dev
git fetch --no-tags premium
git show origin/dev:version.toml
git branch --no-track upstream/dev-2.4.0 origin/dev
just check-fast push
git push premium upstream/dev-2.4.0:upstream/dev-2.4.0
```

### 迁移和审核增强功能

从固定快照创建 `sync/premium-2.4.0`。先查看增强版自共同祖先以来的改动。对于上游大幅重构的版本，用 `-s ours` 把旧 `premium/dev` 作为第二个父提交，保留两边历史和上游文件树。**这个合并本身不会带入任何增强功能。** 按模块迁移仍需保留的代码和测试，逐项验证并提交后再推送迁移分支。

```bash
git diff --stat upstream/dev-2.4.0...premium/dev
git switch -c sync/premium-2.4.0 upstream/dev-2.4.0
git merge --no-ff -s ours premium/dev -m "merge(premium): 保留旧增强版历史，以 2.4.0 上游快照为迁移起点"
# 在此逐项迁移、测试和提交增强功能。
git diff --stat upstream/dev-2.4.0...HEAD
just check-fast push
git push premium sync/premium-2.4.0:sync/premium-2.4.0
```

合并前分别人工审核两份差异。

1. 在增强仓库的 [Compare](https://github.com/StuHelper/UBAA-Premium/compare/upstream/dev-2.4.0...sync/premium-2.4.0) 中，以 `upstream/dev-2.4.0` 为基准，逐项核对迁移后的增强功能、品牌和独立发布配置。
2. 从 `sync/premium-2.4.0` 向增强仓库的 [dev 创建 Draft PR](https://github.com/StuHelper/UBAA-Premium/compare/dev...sync/premium-2.4.0?expand=1)，核对相对旧增强版的完整变更。确认目标仓库为 `StuHelper/UBAA-Premium`。等待[开发检查](../../.github/workflows/dev.yml)通过，人工审核后再转为正式 PR，选择 **Create a merge commit** 保留双方历史。不要压缩、变基或强制覆盖 `dev`。

## 快进发布分支

确认 `premium/dev` 上的发布候选提交已通过验证，核对提交哈希后再快进 `premium-main`。若分支已分叉或提交与验收记录不同，先回到开发分支核对变更并重新验证。[夜间完整验收](../../.github/workflows/dev-nightly.yml)从默认分支触发，复用增强仓库自身 `dev` 的工作流。

```bash
git fetch --no-tags premium
git switch premium-dev
git merge --ff-only premium/dev
git log -1 --oneline
git switch premium-main
git merge --ff-only premium/main
git merge --ff-only premium-dev
just check-fast push
test "$(git rev-parse HEAD)" = "$(git rev-parse premium/dev)" && git push premium premium-main:main
git switch premium-dev
```

## 发布 APK

1. 打开 [UBAA Premium · 发布 APK](https://github.com/StuHelper/UBAA-Premium/actions/workflows/premium-apk.yml)，点击 **Run workflow**，选择 `main`。默认发布，取消勾选时只保留签名构建产物。
2. 成功后从 [最新 Release](https://github.com/StuHelper/UBAA-Premium/releases/latest) 下载以 `-arm64-v8a.apk` 结尾的安装包，仅适用于支持 64 位 ARM 应用的系统。试构建时从本次运行的 `UBAA-Premium-…` 产物下载，签名产物保留 14 天。`unsigned-apk-…` 是签名前的中间文件，不能直接安装。
3. 更新时直接安装新版 Premium APK。工作流不上传商店、普通版下载页或云盘，也不注入普通版的更新服务配置，避免把两个版本的更新混在一起。

每个版本首次发布时沿用 [version.toml](../../version.toml) 的版本和构建号，例如 `2.4.0`、`2401`，对应标签 `v2.4.0`。同一版本再次发布时，应用版本保持不变，标签追加 `-r1`、`-r2`，构建号相应递增。同步到新版本后按新版本重新计算。

## 独立签名

[工作流](../../.github/workflows/premium-apk.yml)把编译、签名、安装验证、发布分成四个阶段。只有签名作业使用限于 `main` 的 `premium-android` 环境。环境中保存专用 PKCS#12 文件的 Base64 值 `PREMIUM_ANDROID_KEYSTORE_BASE64` 和密码 `PREMIUM_ANDROID_STORE_PASSWORD`。密钥别名为 `ubaa-premium`。沿用 Premium 首版的独立证书和 APK Signature Scheme v2、v3。签名后校验[公开证书指纹和安装包内容](../../scripts/release/premium_apk.py)，防止误发原版或混入其他架构。

发布前，工作流分别在 Android 11、16、17 的[临时模拟器](../../scripts/release/premium-install.sh)上验证签名包能首次安装。有上一版正式包时，还会从该版本覆盖升级并检查构建号与 ABI。安装验证不启动应用。

Release 只上传签名 APK，校验文件留在构建产物内。手机提示缺少开发者证书或软件包无效时，可将下载文件的 SHA-256 与 GitHub 提供的附件摘要核对。即使大小相同，内容也可能损坏。校验值不一致时重新下载，保留已安装的旧版和本地数据。校验通过但仍无法安装时，记录系统版本及安装错误码。

本机密钥库和密码文件保存在被 Git 忽略的 `.sign/android/premium/`。请单独加密备份，切勿提交或放入构建产物。删除工作目录或执行 `git clean -fdx` 会丢失本地材料。更换签名密钥会影响现有用户升级。

在已按[开发环境与命令](../development/setup-and-commands.md)准备 Android 和固定 Flutter 工具链的 Linux 机器上，可在增强版根目录进行本地首次构建。签名材料仅交给签名步骤。重发时把两个命令中的 `0` 一起换成修订号。

```bash
source scripts/tools/versions.env
export ANDROID_BUILD_TOOLS
python3 scripts/release/premium_apk.py build 0
python3 scripts/release/premium_apk.py sign 0
```

本地成品在 `dist/premium/`，上述命令不会上传任何文件。
