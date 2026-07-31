<template>
  <div class="archive-bar">
    <div class="archive-main">
      <span class="archive-label">备份位置</span>
      <p v-if="store.appInfo" class="archive-path" :title="store.appInfo.archivePath">
        {{ store.appInfo.archivePath }}
      </p>
    </div>

    <div class="archive-meta" v-if="store.archiveStats || store.appInfo">
      <span>{{ store.appInfo?.indexedFiles ?? store.archiveStats?.totalFiles ?? 0 }} 个</span>
      <span class="sep">·</span>
      <span>{{ store.formatSize(store.archiveStats?.totalSize ?? 0) }}</span>
    </div>

    <div class="archive-actions">
      <button class="btn-ghost" @click="store.openArchiveFolder">打开</button>
      <button class="btn-ghost" @click="store.selectArchiveFolder">更改</button>
    </div>
  </div>
</template>

<script setup lang="ts">
import { useAppStore } from '../stores/app';

const store = useAppStore();
</script>

<style scoped>
.archive-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 12px 16px;
  padding: 14px 18px;
  background: var(--bg-card);
  border-radius: 12px;
  box-shadow: 0 1px 6px var(--shadow);
}

.archive-main {
  flex: 1 1 200px;
  min-width: 0;
}

.archive-label {
  display: block;
  font-size: 11px;
  font-weight: 600;
  color: var(--text-secondary);
  text-transform: uppercase;
  letter-spacing: 0.04em;
  margin-bottom: 4px;
}

.archive-path {
  font-size: 12px;
  color: var(--text-primary);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.archive-meta {
  font-size: 13px;
  color: var(--text-secondary);
  white-space: nowrap;
}

.sep {
  margin: 0 4px;
  opacity: 0.5;
}

.archive-actions {
  display: flex;
  gap: 4px;
  flex-shrink: 0;
}

.btn-ghost {
  background: transparent;
  color: var(--primary);
  font-size: 13px;
  font-weight: 500;
  padding: 6px 12px;
  border-radius: 8px;
  transition: background 0.15s;
}

.btn-ghost:hover {
  background: rgba(232, 168, 124, 0.12);
}
</style>
