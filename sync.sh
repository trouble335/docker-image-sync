#!/bin/bash
set -euxo pipefail  # 增强健壮性：-o pipefail 让管道中任一命令失败都视为整体失败
                    # -u: 遇到未定义变量报错；-e: 任何命令失败立即退出；-x: 打印执行的命令

# ===================== 配置定义 =====================
# 镜像列表文件路径
IMAGES_FILE="images.txt"

# ===================== 前置检查 =====================
# 检查镜像列表文件是否存在
if [ ! -f "$IMAGES_FILE" ]; then
    echo "Error: images.txt not found! Please create it with a list of images to sync."
    exit 1
fi

# 检查必要的环境变量是否已设置
if [ -z "$ACR_REGISTRY" ] || [ -z "$ACR_NAMESPACE" ]; then
    echo "Error: ACR_REGISTRY or ACR_NAMESPACE not set in github variables. Please check your config."
    exit 1
fi

# ===================== 开始同步 =====================
echo "==================================="
echo "Starting Docker image synchronization to ACR..."
echo "Target Registry: ${ACR_REGISTRY}"
echo "Target Namespace: ${ACR_NAMESPACE}"
echo "==================================="

# 遍历 images.txt 文件，逐行处理镜像
# 使用 while read 循环，避免文件名/镜像名含空格时的问题
while IFS= read -r image; do
    # 跳过空行或以 # 开头的注释行
    if [[ -z "$image" || "$image" =~ ^[[:space:]]*# ]]; then
        continue
    fi

    # 清理镜像名前后的空格（防止手动编辑时的多余空格）
    image=$(echo "$image" | xargs)

    echo "--- Processing image: ${image} ---"

    # ===================== 解析镜像信息 =====================
    # 分离原始镜像的仓库名和标签（兼容无标签的情况，默认tag为latest）
    if [[ "$image" == *":"* ]]; then
        original_repo=$(echo "$image" | cut -d ':' -f1)
        original_tag=$(echo "$image" | cut -d ':' -f2)
    else
        original_repo="$image"
        original_tag="latest"
    fi

    # 构造目标 ACR 完整镜像路径
    target_full_image_path="${ACR_REGISTRY}/${ACR_NAMESPACE}/${original_repo}:${original_tag}"

    echo "Original image: ${image}"
    echo "Target ACR image: ${target_full_image_path}"

    # ===================== 检查镜像是否已存在 =====================
    # 检查阿里云ACR是否已有该镜像标签，避免重复同步
    if docker manifest inspect "${target_full_image_path}" > /dev/null 2>&1; then
        echo "${target_full_image_path} 已存在于 ACR，跳过本次同步。"
        echo "-----------------------------------"
        continue
    fi

    echo "Image ${target_full_image_path} not found in ACR. Starting sync..."

    # ===================== 执行镜像同步 =====================
    # 拉取原始镜像
    echo "1/3 Pulling original image: ${image}..."
    docker pull "${image}"

    # 打 ACR 标签
    echo "2/3 Tagging image to ${target_full_image_path}..."
    docker tag "${image}" "${target_full_image_path}"

    # 推送到 ACR
    echo "3/3 Pushing image to ACR..."
    docker push "${target_full_image_path}"

    # ===================== 清理本地镜像 =====================
    # 清理本地镜像，释放 GitHub Actions Runner 磁盘空间
    echo "Cleaning up local images..."
    docker rmi "${image}" > /dev/null 2>&1 || true
    docker rmi "${target_full_image_path}" > /dev/null 2>&1 || true

    echo "✅ Successfully synced: ${image} -> ${target_full_image_path}"
    echo "-----------------------------------"

done < "$IMAGES_FILE"

# ===================== 同步完成 =====================
echo "==================================="
echo "🎉 All specified images processed successfully."
echo "📌 Synchronization process finished."
echo "==================================="