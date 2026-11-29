// Where the frontend finds the backend API.
// Phase 1: the backend runs separately on localhost:8080, so we use a full URL.
// Phase 2 (Step 2.5) changes this to "" so the browser calls a relative path
// (/api/guid) on whatever host served the page: nginx locally, the ALB in AWS.
export const API_BASE_URL = "http://localhost:8080";