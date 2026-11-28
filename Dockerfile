# syntax=docker/dockerfile:1.7
FROM swr.cn-north-4.myhuaweicloud.com/ddn-k8s/docker.io/nvidia/cuda:12.8.1-runtime-ubuntu22.04

ENV TZ=Asia/Shanghai PATH=/opt/venv/bin:$PATH NB_PREFIX=/
RUN sed -i -e 's@http://archive.ubuntu.com/ubuntu/@https://mirrors.ustc.edu.cn/ubuntu/@g' -e 's@http://security.ubuntu.com/ubuntu/@https://mirrors.ustc.edu.cn/ubuntu/@g' /etc/apt/sources.list \
 && apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends openssh-server supervisor ca-certificates git curl wget python3 python3-venv python3-pip vim nano htop tmux tree unzip xz-utils iproute2 procps \
 && rm -rf /var/lib/apt/lists/*

RUN python3 -m venv /opt/venv \
 && python -m pip install --no-cache-dir --upgrade pip \
 && python -m pip install --no-cache-dir --index-url https://download.pytorch.org/whl/cu128 torch==2.7.1
RUN python -m pip install --no-cache-dir --index-url https://mirrors.ustc.edu.cn/pypi/simple \
     numpy==1.26.4 scipy==1.15.3 pandas==2.2.3 rdkit==2024.9.6 e3nn==0.5.8 torch-geometric==2.6.1 \
     spyrmsd networkx PyYAML tqdm matplotlib 'jupyterlab>=4,<5' ipykernel \
 && python -m pip install --no-cache-dir --no-index --find-links https://data.pyg.org/whl/torch-2.7.0+cu128.html \
     'torch-scatter==2.1.2+pt27cu128' 'torch-cluster==1.6.3+pt27cu128' \
 && python -m pip check \
 && python -c "import torch, torch_geometric, torch_scatter, torch_cluster; from e3nn import o3; from rdkit.Chem import AllChem; assert torch.version.cuda == '12.8'"

COPY dsh-boot.sh /opt/dsh/bin/dsh-boot.sh
RUN <<'EOF'
set -eu
mkdir -p /workspace /var/log/supervisor
rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub
cat > /etc/ssh/sshd_config.d/00-notebook.conf <<'CONF'
PermitRootLogin yes
PasswordAuthentication yes
CONF
cat > /usr/local/bin/start-notebook <<'SCRIPT'
#!/bin/sh
set -eu
mkdir -p /run/sshd
ssh-keygen -A
if [ -n "${SSH_ROOT_PASSWORD:-}" ]; then
    printf 'root:%s\n' "$SSH_ROOT_PASSWORD" | chpasswd
    unset SSH_ROOT_PASSWORD
fi
exec /usr/bin/supervisord -n
SCRIPT
chmod 755 /usr/local/bin/start-notebook
cat > /etc/supervisor/conf.d/services.conf <<'CONF'
[supervisord]
nodaemon=true
logfile=/var/log/supervisor/supervisord.log

[program:sshd]
command=/usr/sbin/sshd -D -e
priority=10

[program:jupyter]
command=/opt/venv/bin/jupyter lab --ServerApp.root_dir=/home/jovyan --ServerApp.ip=0.0.0.0 --ServerApp.port=8888 --ServerApp.open_browser=False --ServerApp.allow_root=True --ServerApp.base_url=%(ENV_NB_PREFIX)s
directory=/workspace
priority=20
CONF
mkdir -p /home/jovyan
EOF
WORKDIR /workspace
EXPOSE 22 8888
CMD ["/usr/local/bin/start-notebook"]
