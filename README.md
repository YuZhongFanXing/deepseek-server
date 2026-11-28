# DeepSeek Harness 容器启动指南

适用于能通过 SSH 登录的 Linux x86_64 GPU 容器。本机使用 Windows PowerShell 和 OpenSSH。容器需要能访问 Node.js 下载站和 npm 仓库，首次安装请预留至少 2 GiB 可写空间。

## 1. 在学校平台构建并发布通用镜像

镜像顺序为 `cuda:12.8.1-runtime-ubuntu22.04` → `general-ubuntu22-cu128:v1.0` → 按需构建的任务镜像。

1. 打开平台「文档中心」，取得课题组的 Jupyter + SSH Dockerfile 模板。进入「镜像构建」→「Dockerfile」，新建或上传 Dockerfile。通用镜像以上述 CUDA 12.8.1 / Ubuntu 22.04 镜像为基础，配置通用 Python、PyTorch、Jupyter 和 SSH 环境。完整依赖和启动配置使用课题组模板。
2. 保存并点击「构建」。构建成功后，在「构建列表」发布，回到「我的镜像」复制带标签的完整地址。下方的通用镜像地址是此前发布的示例。若自己的账户已能使用该发布版本，可以直接复用。
3. 如需项目专用依赖，在平台新建另一个 Dockerfile，用已发布的通用镜像完整地址作 `FROM`，加上项目依赖，再构建并发布。创建 Notebook 时填最终要用的那一层镜像的发布地址。

## 2. 在学校平台创建 Notebook

**已发布的通用镜像地址示例**。使用这个版本时，将下面整行粘贴到「Notebook 镜像」字段。自行发布时填「我的镜像」里显示的地址。

```text
114.214.255.101:30002/library/general-ubuntu22-cu128:v1.0
```

登录学校平台，在左侧「镜像构建」→「我的镜像」核对已发布的镜像及标签。已有可用镜像时，可以直接进入「容器列表」→「创建 Notebook」。在「Notebook 镜像」字段手动输入或粘贴完整地址，并选中匹配的条目。

| 用途 | 镜像地址 |
| --- | --- |
| 通用环境，供日常 Notebook 或衍生任务镜像使用 | `114.214.255.101:30002/library/general-ubuntu22-cu128:v1.0` |
| 旧版完整操作指南中的 JupyterLab 示例 | `114.214.255.101:30002/library/vscode-bishe:v1.0` |
| 完整操作指南后续训练任务使用的镜像 | `114.214.255.101:30002/library/vscode-bishe1:v1.0` |

镜像可见性以自己的平台账户为准。任务已有专用镜像时，在同一个字段填写该镜像的完整地址。平台拉取该镜像启动容器，Windows 端从第 4 节开始操作。

1. 在「存储空间」确认有已绑定的用户空间。可以复用现有 PVC，也可以申请一个小的空 PVC。截图里 500 GiB 是已有卷的容量，按项目需要申请即可。

   ![存储空间中的已绑定 PVC 列表](docs/images/storage.png)

2. 回到创建表单，填写 Notebook 名称，按需设置 CPU、内存和显存。在「挂载存储」点「添加挂载」，左侧选择自己的 PVC，右侧填 `/home/jovyan/bishe`，保持「只读挂载」未勾选。若有子路径字段，挂载整个卷时留空。

   ![创建 Notebook 表单中的镜像地址及可写 PVC 挂载](docs/images/create-notebook.png)

3. 点击「创建 Notebook」，在容器列表等待该容器变成 `Running`。

## 3. 创建 SSH 转发

在刚创建的容器对应行打开端口转发入口，点击「创建转发」，协议选 `SSH`，容器内端口填 `22`。等转发就绪，记下右侧的外部端口。下图的 `20042` 是旧实例的示例，新建容器请使用平台实际分配给它的端口。

![SSH 转发列表显示容器端口 22 映射到外部端口 20042](docs/images/ssh-forward.png)

## 4. 在 Windows 克隆并启动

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

## 可选的任务镜像构建

需要添加项目依赖时，可在平台「镜像构建」→「Dockerfile」使用课题组的 Jupyter + SSH 模板，在模板中添加依赖，然后保存并构建。在「构建列表」发布成功后，从「我的镜像」复制完整地址，回到第 2 节填写。

仓库也提供可选的 Dockerfile，可在有 Docker 和基础镜像访问权限的构建机上使用。将示例镜像标签换成平台可拉取且你有权限推送的仓库地址。基础镜像需提供可用的 SSH 服务及容器启动配置。

```powershell
docker build --build-arg BASE_IMAGE=114.214.255.101:30002/library/general-ubuntu22-cu128:v1.0 -t your-registry/your-project/deepseek-server:v1 .
docker push your-registry/your-project/deepseek-server:v1
```

构建时可加 `--build-arg "EXTRA_PACKAGES=包名1 包名2"`。构建好的镜像内含启动脚本，首次启动时会按需安装 Node.js 和 Harness 到挂载。
