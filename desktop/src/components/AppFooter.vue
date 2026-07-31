<template>
  <footer class="app-footer">
    <button type="button" class="install-btn" @click="showDialog = true">
      安装手机端 App
    </button>

    <div class="copyright">
      <p>版权属个人所有</p>
      <p>
        微信号：
        <button type="button" class="link-btn" @click="copyText('hf13935656', '微信号')">
          hf13935656
        </button>
        <span class="sep">·</span>
        电子邮件：
        <button type="button" class="link-btn" @click="copyText('dev4dev@163.com', '邮箱')">
          dev4dev@163.com
        </button>
      </p>
      <p class="tagline">本地传输 · 不上云 · 原画质</p>
    </div>

    <MobileAppInstallDialog :visible="showDialog" @close="showDialog = false" />
  </footer>
</template>

<script setup lang="ts">
import { ref } from 'vue';
import MobileAppInstallDialog from './MobileAppInstallDialog.vue';

const showDialog = ref(false);

async function copyText(text: string, label: string) {
  try {
    await navigator.clipboard.writeText(text);
    window.alert(`已复制${label}：${text}`);
  } catch {
    window.prompt(`请手动复制${label}`, text);
  }
}
</script>

<style scoped>
.app-footer {
  padding: 12px 28px 20px;
  text-align: center;
  -webkit-app-region: no-drag;
}

.install-btn {
  margin-bottom: 14px;
  padding: 10px 22px;
  border: 2px solid var(--primary);
  border-radius: 999px;
  background: transparent;
  color: var(--primary);
  font-size: 14px;
  font-weight: 600;
  cursor: pointer;
  transition: background 0.15s;
}

.install-btn:hover {
  background: rgba(232, 168, 124, 0.12);
}

.copyright {
  color: var(--text-secondary);
  font-size: 11px;
  line-height: 1.7;
}

.copyright p {
  margin: 0;
}

.tagline {
  margin-top: 4px !important;
  opacity: 0.75;
}

.sep {
  margin: 0 6px;
  opacity: 0.5;
}

.link-btn {
  border: none;
  padding: 0;
  background: none;
  color: var(--primary);
  font-size: inherit;
  cursor: pointer;
  text-decoration: underline;
  text-underline-offset: 2px;
}
</style>
