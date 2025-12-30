#!/bin/bash
set -eo pipefail

[ -z "$TG_BOT_TOKEN" ] || [ -z "$TG_CHAT_ID" ] && echo "Telegram credentials not set: TG_BOT_TOKEN='$TG_BOT_TOKEN' TG_CHAT_ID='$TG_CHAT_ID'" && echo "Skipping Telegram message" && :

echo "Fetching total commit count for $KERNEL_REPO_OWNER/$KERNEL_REPO_NAME (branch: ${KERNEL_BRANCH})..."
TOTAL_COMMIT_COUNT=$(curl -sI "https://api.github.com/repos/$KERNEL_REPO_OWNER/$KERNEL_REPO_NAME/commits?per_page=1&sha=${KERNEL_BRANCH}" | grep -i '^link:' \
  | sed -n 's/.*page=\([0-9]*\)>; rel="last".*/\1/p')
echo "Total commits: ${TOTAL_COMMIT_COUNT}"

COMMIT_URL="[${COMMIT_HASH}](${KERNEL_SOURCE_URL}/commit/${COMMIT_HASH})"

GH_ARTIFACT_URL="https://github.com/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
GH_RELEASE_URL="https://github.com/${GITHUB_REPOSITORY}/releases/tag/${RELEASE_TAG}"

[[ "$USE_RELEASE" == "true" ]] && DOWNLOAD_LINK="$GH_RELEASE_URL" || DOWNLOAD_LINK="$GH_ARTIFACT_URL"
DOWNLOAD_URL="[Download]($DOWNLOAD_LINK)"

CAPTION="$([[ "$USE_RELEASE" == "true" ]] && echo "$ROM_TYPE \\- \\#release\\_${TOTAL_COMMIT_COUNT}" || echo "$ROM_TYPE \\- \\#test\\_${TOTAL_COMMIT_COUNT}")

${COMMIT_URL} \\- ${DOWNLOAD_URL}"

[ -n "$TG_TOPIC_ID" ] && CHAT_OPTS="-F chat_id=$TG_CHAT_ID -F message_thread_id=$TG_TOPIC_ID" || CHAT_OPTS="-F chat_id=$TG_CHAT_ID"

curl -s -X POST "https://api.telegram.org/bot$TG_BOT_TOKEN/sendDocument" \
    $CHAT_OPTS \
    -F document=@"$ZIP_NAME" \
    -F caption="$CAPTION" \
    -F parse_mode="MarkdownV2" \
    -F disable_web_page_preview=true
