// Vite config used by flood-run for local development: the frontend's own vite.config.js plus a
// proxy that forwards /api to the backend, so the frontend repo stays independent of where the
// backend runs. Target: FLOOD_API_URL (default http://localhost:8000).
import base from '../frontend/vite.config.js';

const target = process.env.FLOOD_API_URL || 'http://localhost:8000';
const own = typeof base === 'function' ? await base({ command: 'serve', mode: 'development' }) : base ?? {};

export default {
    ...own,
    server: {
        ...own.server,
        proxy: {
            ...own.server?.proxy,
            '/api': { target, changeOrigin: true },
        },
    },
};
