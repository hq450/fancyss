<script setup>
defineProps({ name: String });
const icons = {
  pc: 'M4 4h16a1 1 0 0 1 1 1v11H3V5a1 1 0 0 1 1-1ZM12 16v4m-4 0h8',
  tv: 'M3 6h18v13H3zM8 2l4 4 4-4M6 21h12',
  phone: 'M8 2h8a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2ZM11 18h2',
  nas: 'M4 4h16v7H4zM4 14h16v7H4zM7 7.5h1m-1 10h1',
  game: 'M8 6h8q4 0 5 7l1 4c0 3-3 4-5 2l-3-3h-4l-3 3c-2 2-5 1-5-2l1-4q1-7 5-7Zm0 3v4m-2-2h4m5 1h.2m2-2h.2',
  chip: 'M5 5h14v14H5zM9 9h6v6H9zM9 2v3m6-3v3M9 19v3m6-3v3M2 9h3m-3 6h3m14-6h3m-3 6h3',
  network: 'M9 3h6v5H9zM3 16h6v5H3zm12 0h6v5h-6zM12 8v4m-6 4v-4h12v4',
  device: 'M5 5h14v11H5zM2 19h20',
};
</script>

<template>
  <svg class="fss-device-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"
    stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
    <path :d="icons[name] || icons.device" />
  </svg>
</template>

<style scoped>
.fss-device-icon { width: 1.25em; height: 1.25em; flex: none; }
</style>
