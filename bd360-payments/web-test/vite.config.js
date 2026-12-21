// Runs the Nexora Bank React payment screen on http://localhost:5173
// (the callback and CORS origin allowed in External Client App BD360_Mobile_App).
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
    plugins: [react()],
    resolve: { dedupe: ['react', 'react-dom'] }, // ../react-app files use this folder's React
    server: { fs: { allow: ['..'] } }            // allow importing from ../react-app
});
