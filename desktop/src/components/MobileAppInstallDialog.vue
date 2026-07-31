<template>
  <Teleport to="body">
    <div v-if="visible" class="dialog-backdrop" @click.self="close">
      <div class="dialog-card" role="dialog" aria-labelledby="mobile-install-title">
        <button type="button" class="dialog-close" aria-label="关闭" @click="close">×</button>

        <h2 id="mobile-install-title" class="dialog-title">安装手机端 App</h2>
        <p class="dialog-lead">请使用 <strong>安卓手机</strong> 扫描下方二维码，下载并安装「影伴」。</p>

        <div v-if="loading" class="dialog-loading">正在准备下载…</div>

        <template v-else-if="info?.available">
          <div class="qr-wrap">
            <img :src="info.qrDataUrl" alt="手机端安装二维码" class="qr-image" />
          </div>
          <p class="dialog-tip">{{ info.message }}</p>
          <ul class="dialog-steps">
            <li>手机与电脑连接<strong>同一 WiFi</strong></li>
            <li>用安卓手机<strong>相机或微信</strong>扫描二维码</li>
            <li>浏览器打开后下载 <code>app-release.apk</code> 并安装</li>
            <li>若提示「未知来源」，请在设置中允许安装</li>
          </ul>
          <p class="dialog-meta">
            安装包大小：{{ info.fileSizeLabel }}
            <span class="sep">·</span>
            {{ info.downloadUrl }}
          </p>
        </template>

        <template v-else>
          <div class="missing-box">
            <p>{{ info?.message ?? '未找到手机安装包' }}</p>
            <p class="missing-hint">
              您也可以手动将 <code>app-release.apk</code> 复制到上述目录后，重新打开本窗口。
            </p>
          </div>
        </template>

        <div class="dialog-actions">
          <button
            v-if="info?.apkDir"
            type="button"
            class="btn-ghost"
            @click="openApkFolder"
          >
            打开安装包目录
          </button>
          <button type="button" class="btn-primary" @click="close">知道了</button>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<script setup lang="ts">
import { ref, watch } from 'vue';
import type { MobileAppInstallInfo } from '../types/photomate';

const props = defineProps<{ visible: boolean }>();
const emit = defineEmits<{ close: [] }>();

const loading = ref(false);
const info = ref<MobileAppInstallInfo | null>(null);

async function loadInfo() {
  loading.value = true;
  try {
    info.value = await window.photomate.getMobileAppInstallInfo();
  } finally {
    loading.value = false;
  }
}

function close() {
  emit('close');
}

async function openApkFolder() {
  await window.photomate.openMobileApkFolder();
}

watch(
  () => props.visible,
  (open) => {
    if (open) {
      void loadInfo();
    }
  },
);
</script>

<style scoped>
.dialog-backdrop {
  position: fixed;
  inset: 0;
  z-index: 1000;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 24px;
  background: rgba(45, 38, 32, 0.45);
  -webkit-app-region: no-drag;
}

.dialog-card {
  position: relative;
  width: min(420px, 100%);
  max-height: min(90vh, 720px);
  overflow-y: auto;
  padding: 28px 24px 22px;
  border-radius: 16px;
  background: var(--bg-card);
  box-shadow: 0 12px 40px rgba(45, 38, 32, 0.18);
}

.dialog-close {
  position: absolute;
  top: 10px;
  right: 12px;
  width: 32px;
  height: 32px;
  border: none;
  background: transparent;
  color: var(--text-secondary);
  font-size: 24px;
  line-height: 1;
  cursor: pointer;
  border-radius: 8px;
}

.dialog-close:hover {
  background: rgba(232, 168, 124, 0.12);
}

.dialog-title {
  margin: 0 0 8px;
  font-size: 20px;
  font-weight: 700;
  color: var(--text-primary);
}

.dialog-lead {
  margin: 0 0 18px;
  font-size: 14px;
  line-height: 1.6;
  color: var(--text-secondary);
}

.dialog-loading {
  padding: 40px 0;
  text-align: center;
  color: var(--text-secondary);
}

.qr-wrap {
  display: flex;
  justify-content: center;
  margin-bottom: 14px;
}

.qr-image {
  width: 280px;
  height: 280px;
  border-radius: 12px;
  box-shadow: 0 2px 12px var(--shadow);
}

.dialog-tip {
  margin: 0 0 12px;
  font-size: 13px;
  color: var(--text-primary);
  text-align: center;
}

.dialog-steps {
  margin: 0 0 14px;
  padding-left: 20px;
  font-size: 13px;
  line-height: 1.7;
  color: var(--text-secondary);
}

.dialog-meta {
  margin: 0 0 18px;
  font-size: 11px;
  line-height: 1.5;
  color: var(--text-secondary);
  word-break: break-all;
}

.sep {
  margin: 0 4px;
}

.missing-box {
  padding: 16px;
  margin-bottom: 16px;
  border-radius: 12px;
  background: rgba(232, 168, 124, 0.1);
}

.missing-box p {
  margin: 0 0 8px;
  font-size: 13px;
  line-height: 1.6;
  color: var(--text-primary);
}

.missing-hint {
  color: var(--text-secondary) !important;
}

code {
  font-family: Consolas, 'Courier New', monospace;
  font-size: 12px;
}

.dialog-actions {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  flex-wrap: wrap;
}

.btn-primary {
  padding: 10px 20px;
  border: none;
  border-radius: 10px;
  background: var(--primary);
  color: #fff;
  font-size: 14px;
  font-weight: 600;
  cursor: pointer;
}

.btn-ghost {
  padding: 10px 16px;
  border: none;
  border-radius: 10px;
  background: transparent;
  color: var(--primary);
  font-size: 13px;
  font-weight: 500;
  cursor: pointer;
}

.btn-ghost:hover {
  background: rgba(232, 168, 124, 0.12);
}
</style>
