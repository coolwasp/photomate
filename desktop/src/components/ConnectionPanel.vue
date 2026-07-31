<template>

  <div :class="['connection-panel', { compact }]">

    <template v-if="compact">

      <div class="status-chip" :class="statusClass" :title="compactTitle">

        <span class="status-dot"></span>

        <span class="status-label">{{ compactLabel }}</span>

      </div>

    </template>



    <template v-else>

      <div class="status-row">

        <div class="status-icon">{{ store.connectionStatus.icon }}</div>

        <div class="status-info">

          <h2>{{ store.connectionStatus.label }}</h2>

          <p class="status-hint">{{ store.connectionStatus.hint }}</p>

          <ul v-if="store.connectedTcpDevices.length > 0" class="device-list">

            <li v-for="device in store.connectedTcpDevices" :key="device.deviceId">

              <span class="device-dot"></span>

              <span class="device-name">{{ device.deviceName || '手机' }}</span>

              <span v-if="device.platform" class="device-platform">{{ platformLabel(device.platform) }}</span>

            </li>

          </ul>

          <div v-if="store.adbDiagnostics && !store.usbConnected" class="adb-box">

            <p class="adb-message">{{ store.adbDiagnostics.message }}</p>

            <pre class="adb-hint">{{ store.adbDiagnostics.hint }}</pre>

            <p v-if="store.adbDiagnostics.adbPath" class="adb-path">

              adb: {{ store.adbDiagnostics.adbPath }}

            </p>

          </div>

        </div>

      </div>

    </template>

  </div>

</template>



<script setup lang="ts">

import { computed, onMounted } from 'vue';

import { useAppStore } from '../stores/app';



defineProps<{ compact?: boolean }>();



const store = useAppStore();



const statusClass = computed(() => {

  if (store.usbConnected || store.connectedTcpDevices.length > 0 || store.connectedDevice) {

    return 'connected';

  }

  if (store.devices.length > 0) return 'discovered';

  return 'waiting';

});



const compactLabel = computed(() => {

  if (store.connectedTcpDevices.length > 0) {

    return store.connectedDeviceNamesLabel;

  }

  return store.connectionStatus.label;

});



const compactTitle = computed(() => {

  if (store.connectedTcpDevices.length === 0) {

    return store.connectionStatus.hint;

  }

  const names = store.connectedTcpDevices.map((d) => d.deviceName || '手机').join('、');

  return `${names} · ${store.connectionStatus.hint}`;

});



function platformLabel(platform: string): string {

  if (platform === 'android') return 'Android';

  if (platform === 'ios') return 'iOS';

  return platform;

}



onMounted(() => {

  store.init();

});

</script>



<style scoped>

.connection-panel.compact {

  -webkit-app-region: no-drag;

}



.status-chip {

  display: inline-flex;

  align-items: center;

  gap: 8px;

  max-width: min(360px, 42vw);

  padding: 6px 14px;

  border-radius: 999px;

  font-size: 13px;

  font-weight: 500;

  background: var(--bg-card);

  box-shadow: 0 1px 4px var(--shadow);

}



.status-dot {

  width: 8px;

  height: 8px;

  border-radius: 50%;

  background: var(--text-secondary);

  flex-shrink: 0;

}



.status-chip.waiting .status-dot {

  background: var(--primary);

  animation: pulse 1.5s infinite;

}



.status-chip.discovered .status-dot {

  background: var(--primary);

}



.status-chip.connected .status-dot {

  background: var(--success);

}



.status-label {

  color: var(--text-primary);

  overflow: hidden;

  text-overflow: ellipsis;

  white-space: nowrap;

}



@keyframes pulse {

  0%,

  100% {

    opacity: 1;

    transform: scale(1);

  }

  50% {

    opacity: 0.5;

    transform: scale(1.15);

  }

}



.status-row {

  display: flex;

  align-items: flex-start;

  gap: 16px;

}



.status-icon {

  font-size: 40px;

}



.status-info h2 {

  font-size: 20px;

  font-weight: 600;

  margin-bottom: 4px;

}



.status-info p {

  color: var(--text-secondary);

  font-size: 14px;

}



.device-list {

  list-style: none;

  margin: 12px 0 0;

  padding: 0;

  display: flex;

  flex-direction: column;

  gap: 8px;

}



.device-list li {

  display: flex;

  align-items: center;

  gap: 8px;

  padding: 8px 12px;

  border-radius: 10px;

  background: var(--bg-card);

  box-shadow: 0 1px 4px var(--shadow);

}



.device-dot {

  width: 8px;

  height: 8px;

  border-radius: 50%;

  background: var(--success);

  flex-shrink: 0;

}



.device-name {

  font-size: 14px;

  font-weight: 600;

  color: var(--text-primary);

}



.device-platform {

  margin-left: auto;

  font-size: 12px;

  color: var(--text-secondary);

}



.adb-box {

  margin-top: 12px;

  padding: 12px 14px;

  border-radius: 10px;

  background: var(--bg-card);

  box-shadow: 0 1px 4px var(--shadow);

}



.adb-message {

  font-size: 13px;

  font-weight: 600;

  color: var(--text-primary);

  margin-bottom: 6px;

}



.adb-hint {

  font-family: inherit;

  font-size: 12px;

  line-height: 1.5;

  white-space: pre-wrap;

  color: var(--text-secondary);

  margin: 0;

}



.adb-path {

  margin-top: 8px;

  font-size: 11px;

  color: var(--text-secondary);

  word-break: break-all;

}

</style>


