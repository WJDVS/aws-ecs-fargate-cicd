// aws-ecs-fargate-cicd backend API
// Returns SUCCESS plus a GUID. Every route lives under /api so the same paths
// work locally, in docker compose (Phase 2) and behind the ALB (Phase 3),
// because the ALB forwards /api/* to this service without stripping the prefix.

import express from "express";
import cors from "cors";
import { randomUUID } from "node:crypto";

const PORT = Number(process.env.PORT) || 8080;
// Only needed in Phase 1, when the page (localhost:3000) and the API
// (localhost:8080) are different origins. Behind one ALB they share an origin.
const CORS_ORIGIN = process.env.CORS_ORIGIN || "http://localhost:3000";

const app = express();
app.use(cors({ origin: CORS_ORIGIN }));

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

// Main endpoint: the frontend shows SUCCESS plus this GUID.
app.get("/api/guid", (req, res) => {
	res.json({ message: "SUCCESS", guid: randomUUID() });
});

// Health check: the ALB target group calls this to decide if a task is healthy.
app.get("/api/health", (req, res) => {
	res.json({ status: "ok" });
});

// Anything else gets a clear 404 in JSON.
app.use((req, res) => {
	res.status(404).json({ error: "Not found", path: req.originalUrl });
});

const server = app.listen(PORT, "0.0.0.0", () => {
	console.log(`Backend listening on port ${PORT}`);
});

// ECS sends SIGTERM before stopping a task. Finish open requests, then exit.
for (const signal of ["SIGTERM", "SIGINT"]) {
	process.on(signal, () => {
		console.log(`${signal} received, shutting down`);
		server.close(() => process.exit(0));
	});
}
