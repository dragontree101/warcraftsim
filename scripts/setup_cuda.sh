#!/usr/bin/env bash
# 把 /usr/local/cuda-12.8 设为默认 CUDA toolkit（nvcc 12.8 与 torch cu121 同主版本，可编译 torch 扩展）。
# 背景：/usr/bin/nvcc 是 apt 的 11.5（编 torch cu121 扩展必败），/usr/local/cuda 默认链到 13.2
# （torch cpp_extension 拒绝 major 不一致）。已装的 12.8 才是对齐 cu121 的选择。
# 用法: bash scripts/setup_cuda.sh          # 配置 + 验证
#       bash scripts/setup_cuda.sh --check  # 只验证不修改
set -euo pipefail

CUDA_12=/usr/local/cuda-12.8

if [[ "${1:-}" != "--check" ]]; then
  if [[ ! -x "$CUDA_12/bin/nvcc" ]]; then
    echo "error: $CUDA_12/bin/nvcc not found; install cuda-toolkit-12-x first" >&2
    exit 1
  fi
  # 写入 ~/.bashrc（带 guard，避免重复追加）
  if ! grep -q "CUDA_HOME=/usr/local/cuda-12.8" ~/.bashrc; then
    cat >> ~/.bashrc <<'EOF'

# CUDA 12.8 toolkit (torch cu121 兼容; 覆盖 /usr/bin/nvcc 的 11.5)
export CUDA_HOME=/usr/local/cuda-12.8
export PATH="$CUDA_HOME/bin:$PATH"
EOF
    echo "已写入 ~/.bashrc (CUDA_HOME=/usr/local/cuda-12.8)"
  else
    echo "~/.bashrc 已有 CUDA 12.8 配置，跳过"
  fi
fi

# 验证：当前 shell 立即生效并检查编译链
export CUDA_HOME="$CUDA_12"
export PATH="$CUDA_HOME/bin:$PATH"
echo "nvcc: $(nvcc --version | tail -1)"
command -v nvcc
