// aws-ecs-fargate-cicd backend API
// Returns SUCCESS plus a GUID. Every route lives under /api so the same paths
// work locally, in docker compose and behind the ALB, because the ALB forwards
// /api/* to this service without stripping the prefix.
// The browser always calls the API on the same origin as the page (Vite proxy,
// nginx in compose, the ALB in AWS), so no CORS configuration is needed.

import express from "express";
import { randomUUID } from "node:crypto";

const PORT = Number(process.env.PORT) || 8080;

// The commit this image was built from (set at build time by the Dockerfile's
// APP_VERSION build argument). "dev" when running locally without it.
const VERSION = process.env.APP_VERSION || "dev";

const app = express();

// Don't advertise the framework in every response ("X-Powered-By: Express").
// Less information for attackers; no effect on how the app works.
app.disable("x-powered-by");

// One log line per request, as JSON, so CloudWatch Logs can search it later.
app.use((req, res, next) => {
  const start = Date.now();
  res.on("finish", () => {
    console.log(JSON.stringify({
      time: new Date().toISOString(),
      method: req.method,
      path: req.originalUrl,
      status: res.statusCode,
      ms: Date.now() - start
    }));
  });
  next();
});

// Main endpoint: the frontend shows SUCCESS plus this GUID, and the version
// tells anyone which commit is live.
app.get("/api/guid", (req, res) => {
  res.json({ message: "SUCCESS", guid: randomUUID(), version: VERSION });
});

// Health check: the ALB target group calls this to decide if a task is healthy.
// PHASE 6 FAILURE DRILL - DELIBERATELY BROKEN, reverted in the next commit:
// answering 500 makes the load balancer mark every new task unhealthy, so the
// ECS deployment circuit breaker rolls the deployment back.
app.get("/api/health", (req, res) => {
  res.status(500).json({ status: "broken on purpose (Phase 6 failure drill)" });
});

// Anything else gets a clear 404 in JSON.
app.use((req, res) => {
  res.status(404).json({ error: "Not found", path: req.originalUrl });
});

const server = app.listen(PORT, "0.0.0.0", () => {
  console.log(`Backend listening on port ${PORT} (version ${VERSION})`);
});

// ECS sends SIGTERM before stopping a task. Finish open requests, then exit.
for (const signal of ["SIGTERM", "SIGINT"]) {
  process.on(signal, () => {
    console.log(`${signal} received, shutting down`);
    server.close(() => process.exit(0));
  });
}