// Where the frontend finds the backend API.
// "" means "the same host that served this page", so the browser calls the
// relative path /api/guid:
//   - npm run dev     -> Vite dev server proxies /api to localhost:8080
//   - docker compose  -> nginx (local-only config) forwards /api to the backend container
//   - AWS             -> the ALB routes /api/* to the backend service
// One image works everywhere because no hostname is baked in.
export const API_BASE_URL = "";