# DeepSeek Harness 容器启动指南

适用于能通过 SSH 登录的 Linux x86_64 GPU 容器。本机使用 Windows PowerShell 和 OpenSSH。容器需要能访问 Node.js 下载站和 npm 仓库，首次安装请预留至少 2 GiB 可写空间。

## 1. 准备容器

- 在学校平台选择通用镜像 `general-ubuntu22-cu128:v1.0` 或基于它构建的任务镜像。仓库的 Dockerfile 可以通过 `BASE_IMAGE` 指定通用镜像，通过 `EXTRA_PACKAGES` 添加项目依赖。使用学校镜像需要有对应镜像仓库的访问权限。
- 把已有 PVC 或新建的空 PVC 以可写方式挂到 `/home/jovyan/bishe`。已有 PVC 可以复用，保留其中的 Harness 登录状态和会话。
- 等容器进入 `Running`，在容器列表创建 SSH 转发，容器内端口填 `22`，记下平台分配的外部端口。

## 2. 克隆并启动

在本机 PowerShell 执行。将主机和端口改成平台给出的 SSH 地址和外部端口。

```powershell
git clone https://github.com/YuZhongFanXing/deepseek-server.git
cd deepseek-server
$server = "114.214.255.101"
$port = 20042
scp -P $port .\dsh-boot.sh "root@${server}:/home/jovyan/bishe/dsh-boot.sh"
.\dsh-web.ps1 -TargetHost $server -Port $port
```

首次连接时核对 SSH 主机密钥，按提示输入容器 root 密码。上传成功后再运行启动命令。若挂载已有这个脚本，或使用本仓库 Dockerfile 构建的镜像，可跳过上传。

如果本机还没有默认的 SSH 密钥，先运行 `ssh-keygen -t ed25519`，接受默认文件路径，再执行启动命令。首次启动时脚本可通过容器密码安装公钥。已有密钥时保留原文件。

脚本通过本机 `127.0.0.1:13080` 转发到容器的 `127.0.0.1:3080`。首次安装可能需要几分钟。等待 `page OK (HTTP 200)`，浏览器会自动打开。如果没有自动打开，使用脚本输出的完整带 token 链接。首次使用时在网页按提示登录 DeepSeek 或填写 API Key。

## 后续使用

- 重建容器后挂同一个 PVC，用新外部端口重新运行 `dsh-web.ps1`。
- 本机 13080 已被另一容器使用时，加 `-LocalPort 13081`。
- 上传报 `dest open ... Failure` 时，核对外部端口对应的容器和 PVC 的挂载路径、读写设置。
- 两个容器可共用可多点读写的 PVC。同时运行 Harness 时要使用不同的状态目录，避免覆盖同一份会话。
- 请勿分享含 token 的链接、API Key 或容器密码。

## 可选的任务镜像

在有 Docker 和基础镜像访问权限的构建机上执行。将示例镜像标签换成平台可拉取且你有权限推送的仓库地址。基础镜像需提供可用的 SSH 服务及容器启动配置。

```powershell
docker build --build-arg BASE_IMAGE=114.214.255.101:30002/library/general-ubuntu22-cu128:v1.0 -t your-registry/your-project/deepseek-server:v1 .
docker push your-registry/your-project/deepseek-server:v1
```

构建时可加 `--build-arg "EXTRA_PACKAGES=包名1 包名2"`。构建好的镜像内含启动脚本，首次启动时会按需安装 Node.js 和 Harness 到挂载。
