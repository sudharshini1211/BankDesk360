// Builds the Nexora Bank payment screen (../react-app) into dist/ for the Android app (Capacitor).
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
    plugins: [react()],
    resolve: { dedupe: ['react', 'react-dom'] }, // ../react-app files use this folder's React
    server: { fs: { allow: ['..'] } }
});
