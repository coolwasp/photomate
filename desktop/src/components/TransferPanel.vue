<template>
  <div class="card transfer-panel">
    <template v-if="store.isTransferring && store.transferProgress">
      <div class="transfer-header">
        <h2>正在接收</h2>
        <span class="progress-percent">
          {{ progressPercent }}%
        </span>
      </div>
      <div class="progress-bar">
        <div
          class="progress-bar-fill"
          :style="{ width: `${progressPercent}%` }"
        ></div>
      </div>
      <p class="transfer-detail">
        <template v-if="store.filesTotal > 0">
          文件 {{ store.completedFiles }} / {{ store.filesTotal }}
          ·
        </template>
        {{ store.formatSize(store.transferProgress.transferredBytes) }}
        /
        {{ store.formatSize(store.transferProgress.totalBytes) }}
      </p>
      <p v-if="store.currentFileName" class="current-file">
        当前：{{ store.currentFileName }}
      </p>
      <p v-if="connectedDeviceLine" class="device-line">
        来自：{{ connectedDeviceLine }}
      </p>
      <p class="log-hint">
        <button type="button" class="btn-link-inline" @click="store.openTransferLog">
          打开传输日志
        </button>
        <span v-if="store.appInfo?.transferLogPath" class="log-path">
          {{ store.appInfo.transferLogPath }}
        </span>
      </p>
    </template>

    <template v-else-if="store.lastTransferSummary">
      <div class="complete-banner">
        <h2>传输完成</h2>
        <p>
          {{ store.lastTransferSummary.fileCount }} 个文件，
          {{ store.formatSize(store.lastTransferSummary.totalBytes) }}
        </p>
      </div>
      <div class="action-row">
        <button class="btn-primary" @click="store.openArchiveFolder">
          打开备份文件夹
        </button>
        <button class="btn-link" @click="store.openAiFilter">
          打开照片筛选工具
        </button>
      </div>
    </template>

    <template v-else>
      <div class="idle-state">
        <h2>{{ idleTitle }}</h2>
        <p class="idle-hint">{{ store.connectionStatus.hint }}</p>
        <p v-if="store.connectedTcpDevices.length > 0" class="device-line">
          <template v-if="store.connectedTcpDevices.length === 1">
            {{ store.connectedTcpDevices[0].deviceName }}
          </template>
          <template v-else>
            {{ store.connectedTcpDevices.map((d) => d.deviceName).join('、') }}
            （{{ store.connectedTcpDevices.length }} 台）
          </template>
        </p>
        <p v-else-if="store.connectedDevice" class="device-line">
          {{ store.connectedDevice.deviceName }}
        </p>
        <p v-else-if="store.appInfo" class="device-line muted">
          本机 {{ store.appInfo.localIp }} · 端口 52889
        </p>
        <p class="idle-guide">在手机上打开影伴，选择照片后点击「一键传输」</p>
        <button type="button" class="btn-link-inline" @click="store.openTransferLog">
          打开传输日志（排查失败原因）
        </button>
      </div>
    </template>
  </div>
</template>

<script setup lang="ts">
import { computed } from 'vue';
import { useAppStore } from '../stores/app';

const store = useAppStore();

const progressPercent = computed(() => {
  const progress = store.transferProgress?.progress ?? 0;
  return Math.min(100, Math.max(0, Math.round(progress * 100)));
});

const idleTitle = computed(() => {
  if (store.usbConnected) return '有线已连接，等待发送';
  if (store.connectedTcpDevices.length === 1) {
    return `${store.connectedTcpDevices[0].deviceName || '手机'} 已连接`;
  }
  if (store.connectedTcpDevices.length > 1) {
    return `${store.connectedTcpDevices.length} 台手机已连接`;
  }
  if (store.connectedDevice?.deviceName) {
    return `${store.connectedDevice.deviceName} 已连接`;
  }
  return '等待手机连接';
});

const connectedDeviceLine = computed(() => {
  if (store.connectedTcpDevices.length === 0) return '';
  return store.connectedTcpDevices.map((d) => d.deviceName || '手机').join('、');
});
</script>

<style scoped>
.transfer-panel {
  padding: 28px 32px;
}

.transfer-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  margin-bottom: 16px;
}

.transfer-header h2 {
  font-size: 17px;
  font-weight: 600;
}

.progress-percent {
  font-size: 22px;
  font-weight: 700;
  color: var(--primary);
}

.transfer-detail {
  margin-top: 10px;
  color: var(--text-secondary);
  font-size: 13px;
}

.current-file {
  margin-top: 6px;
  color: var(--text-secondary);
  font-size: 12px;
  word-break: break-all;
}

.log-hint {
  margin-top: 10px;
  font-size: 11px;
  color: var(--text-secondary);
}

.btn-link-inline {
  background: none;
  border: none;
  padding: 0;
  color: var(--primary);
  cursor: pointer;
  font-size: inherit;
  text-decoration: underline;
}

.log-path {
  display: block;
  margin-top: 4px;
  word-break: break-all;
  opacity: 0.85;
}

.complete-banner {
  margin-bottom: 20px;
}

.complete-banner h2 {
  font-size: 18px;
  font-weight: 600;
  color: var(--success);
}

.complete-banner p {
  color: var(--text-secondary);
  font-size: 14px;
  margin-top: 6px;
}

.action-row {
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.btn-link {
  background: none;
  color: var(--primary);
  font-size: 14px;
  font-weight: 500;
  padding: 8px;
}

.btn-link:hover {
  text-decoration: underline;
}

.idle-state h2 {
  font-size: 22px;
  font-weight: 600;
  margin-bottom: 8px;
}

.idle-hint {
  color: var(--text-secondary);
  font-size: 14px;
  line-height: 1.5;
}

.device-line {
  margin-top: 12px;
  font-size: 14px;
  font-weight: 500;
  color: var(--success);
}

.device-line.muted {
  color: var(--text-secondary);
  font-weight: 400;
  font-size: 13px;
}

.idle-guide {
  margin-top: 20px;
  padding-top: 20px;
  border-top: 1px solid var(--divider);
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.6;
}
</style>
