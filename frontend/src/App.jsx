import { useCallback, useEffect, useState } from "react";
import { API_BASE_URL } from "./config.js";

export default function App() {
  // status is one of: "loading", "success", "error"
  const [status, setStatus] = useState("loading");
  const [guid, setGuid] = useState("");
  const [version, setVersion] = useState("");
  const [error, setError] = useState("");

  const fetchGuid = useCallback(async () => {
    setStatus("loading");
    setError("");
    try {
      const response = await fetch(`${API_BASE_URL}/api/guid`);
      if (!response.ok) {
        throw new Error(`Backend answered HTTP ${response.status}`);
      }
      const data = await response.json();
      setGuid(data.guid);
      setVersion(data.version || "");
      setStatus(data.message === "SUCCESS" ? "success" : "error");
    } catch (err) {
      setError(err.message);
      setStatus("error");
    }
  }, []);

  // Call the backend once when the page loads.
  useEffect(() => {
    fetchGuid();
  }, [fetchGuid]);

  return (
    <main className="card">
      <h1>aws-ecs-fargate-cicd</h1>
      <p className="muted">Deployed automatically by Jenkins on every push to main</p>

      {status === "loading" && <p className="muted">Contacting the backend…</p>}

      {status === "success" && (
        <>
          <p className="success">SUCCESS</p>
          <p className="guid">{guid}</p>
          {version && <p className="muted">version {version}</p>}
        </>
      )}

      {status === "error" && (
        <>
          <p className="failure">Could not reach the backend</p>
          <p className="muted">{error}</p>
        </>
      )}

      <button onClick={fetchGuid} disabled={status === "loading"}>
        Get a new GUID
      </button>
    </main>
  );
}