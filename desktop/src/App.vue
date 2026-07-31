<template>

  <div class="app">

    <header class="titlebar">

      <div class="brand">

        <span class="brand-mark">影伴</span>

        <span class="brand-sub">PhotoMate</span>

      </div>

      <ConnectionPanel compact />

    </header>



    <main class="main">

      <TransferPanel />

      <ArchivePanel />

    </main>



    <AppFooter />

  </div>

</template>



<script setup lang="ts">

import ConnectionPanel from './components/ConnectionPanel.vue';

import TransferPanel from './components/TransferPanel.vue';

import ArchivePanel from './components/ArchivePanel.vue';

import AppFooter from './components/AppFooter.vue';

</script>



<style scoped>

.app {

  min-height: 100vh;

  display: flex;

  flex-direction: column;

  background: var(--bg-primary);

}



.titlebar {

  display: flex;

  align-items: center;

  justify-content: space-between;

  gap: 16px;

  padding: 20px 28px 12px;

  -webkit-app-region: drag;

}



.brand {

  display: flex;

  align-items: baseline;

  gap: 8px;

  flex-shrink: 0;

}



.brand-mark {

  font-size: 20px;

  font-weight: 700;

  color: var(--text-primary);

  letter-spacing: 0.02em;

}



.brand-sub {

  font-size: 12px;

  color: var(--text-secondary);

  font-weight: 500;

}



.main {

  flex: 1;

  padding: 8px 28px 16px;

  display: flex;

  flex-direction: column;

  gap: 16px;

  max-width: 720px;

  margin: 0 auto;

  width: 100%;

}

</style>


