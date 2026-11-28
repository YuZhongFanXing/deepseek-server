# DeepSeek Harness 容器启动指南

适用于能通过 SSH 登录的 Linux x86_64 GPU 容器。本机使用 Windows PowerShell 和 OpenSSH。容器需要能访问 Node.js 下载站和 npm 仓库，首次安装请预留至少 2 GiB 可写空间。

## 1. 在学校平台构建并发布通用镜像

镜像顺序为 `cuda:12.8.1-runtime-ubuntu22.04` → `general-ubuntu22-cu128:v1.0` → 按需构建的任务镜像。

1. 打开平台「文档中心」，取得课题组的 Jupyter + SSH Dockerfile 模板。进入「镜像构建」→「Dockerfile」，新建或上传 Dockerfile。通用镜像以上述 CUDA 12.8.1 / Ubuntu 22.04 镜像为基础，配置通用 Python、PyTorch、Jupyter 和 SSH 环境。也可以用本仓库的 Dockerfile 和 dsh-boot.sh 作为构建上下文。
2. 保存并点击「构建」。构建成功后，在「构建列表」发布，回到「我的镜像」复制带标签的完整地址。下方的通用镜像地址是此前发布的示例。若自己的账户已能使用该发布版本，可以直接复用。
3. 如需项目专用依赖，在平台新建另一个 Dockerfile，用已发布的通用镜像完整地址作 `FROM`，加上项目依赖，再构建并发布。创建 Notebook 时填最终要用的那一层镜像的发布地址。

![Platform build list showing the published image](docs/images/image-build.png)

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

![Harness workspace picker showing project folders](docs/images/workspace-picker.png)

## Q&A

### 换项目时，需要新建存储空间吗？

可以复用同一个 `bishe` PVC。在 File Browser 首页点 **New folder**，给每个项目建一个目录，例如 `/home/jovyan/bishe/new-project`。它和 `torsional-diffusion` 同级，都在卷内。把代码、数据和实验输出放在各自目录下。若把目录建成 `/home/jovyan/new-project`，它位于当前挂载范围之外。

### 换镜像时，挂载路径还要填 /home/jovyan/bishe 吗？

沿用仓库的启动脚本时，选原来的 `bishe (juicefs)`，路径填 `/home/jovyan/bishe`，保持「只读挂载」未勾选。「Notebook 镜像」填新项目的发布地址。各项目的镜像可继承同一个通用镜像，再加入专用依赖。截图中的镜像和计算资源是示例。

![换项目镜像时仍把 bishe 可写挂载到 /home/jovyan/bishe](docs/images/qa-notebook-mount.png)

### 换镜像后，怎么启动 Harness？原会话还在吗？

新镜像需提供可用的 SSH 服务，并能运行 Node.js 和 Harness。使用同一个卷和默认状态目录时，旧会话仍在 `/home/jovyan/bishe/.dsh-state/sessions/`。界面显示的会话可能随工作区切换。当前配置可从卷上的 `.dsh-node/` 和 `.dsh-app/` 加载程序。也可以在基础镜像中预装程序，项目镜像继承它，登录状态和会话继续存到卷上。

卷根目录已有 `dsh-boot.sh` 时可跳过上传。容器进入 `Running` 后创建 SSH 转发，在仓库目录用新容器分配的外部端口运行启动脚本。例如外部端口为 `20043` 时运行：

```powershell
.\dsh-web.ps1 -TargetHost 114.214.255.101 -Port 20043
```

网页打开后选择对应的项目目录。两个容器同时运行 Harness 时，应分别指定不同的状态目录，避免覆盖会话。

### 浅色文件是什么？可以直接在网页里改文件吗？

打开平台「存储空间」，点击卷右侧的蓝色文件夹图标，进入 File Browser。浅色条目是名称以 `.` 开头的隐藏文件或目录，深色条目是普通文件或目录。图中的 Harness、Codex 持久状态与项目目录都位于同一个 PVC。

![File Browser 显示同卷的隐藏状态目录和普通项目目录](docs/images/qa-volume-files.png)

在网页里打开有写权限的文本文件，编辑后点右上角的保存图标。也可以用上传按钮将 `dsh-boot.sh` 放到卷根目录。挂载同一卷的容器会看到这些文件。

### 500 GiB 需要为每个容器再申请一次吗？

多个容器可以复用已有的 `ReadWriteMany` PVC，共享同一份文件和容量。个人页面的存储配额显示已分配容量，File Browser 的用量条显示卷的实际使用量。只有需要单独划分存储容量或访问权限时，再考虑另建 PVC。

## 使用仓库 Dockerfile 构建

将仓库根目录作为构建上下文，确保 Dockerfile 和 dsh-boot.sh 在同一目录。需要项目依赖时，可以修改 Python 安装步骤，或发布镜像后用其完整地址作为项目镜像的 FROM。

新建容器时通过平台的运行时环境变量配置 SSH_ROOT_PASSWORD（示例占位符 <SSH_ROOT_PASSWORD>）和 JUPYTER_TOKEN（示例占位符 <JUPYTER_TOKEN>），或使用平台配置的 SSH 公钥。按第 2 节挂载 PVC。镜像内已包含启动脚本，首次运行 Harness 时按需将 Node.js 和 Harness 安装到挂载。

如果使用已经运行的容器，直接在新克隆的目录执行第 4 节的 scp 和 PowerShell 启动命令即可，无需运行本地 Docker。空 PVC 第一次会多出程序下载和安装步骤，网页也可能要求首次登录或填 API Key。上传完成后 PVC 根目录会保留 dsh-boot.sh。
