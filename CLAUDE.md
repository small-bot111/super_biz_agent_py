# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

SuperBizAgent is an enterprise AI operations (AIOps) assistant built on FastAPI + LangChain + LangGraph. It provides RAG-based Q&A with a Milvus vector store, an AIOps diagnostic system using the Plan-Execute-Replan pattern, and MCP-protocol tool servers for log queries and monitoring data. The LLM backend is Aliyun DashScope (Qwen models accessed via OpenAI-compatible API).

## Common commands

All commands assume the virtual environment is activated. The project uses `uv` for package management.

```bash
# Install dependencies (development)
uv pip install -e ".[dev]"

# Run the FastAPI dev server (hot reload)
uvicorn app.main:app --reload --host 0.0.0.0 --port 9900

# Run tests (from pyproject.toml config)
pytest tests/ -v --cov=app --cov-report=term-missing

# Format code (ruff, matching pyproject.toml settings)
ruff check --fix app/ && ruff format app/

# Lint only
ruff check app/

# Type check (mypy, per pyproject.toml)
mypy app/

# Start Milvus via Docker
docker compose -f vector-database.yml up -d

# Start MCP servers (separate terminals)
python mcp_servers/cls_server.py      # CLS log query, port 8003
python mcp_servers/monitor_server.py  # Monitor data, port 8004
```

On Windows, use `.\start-windows.bat` and `.\stop-windows.bat` instead of Makefile targets. The Makefile is written for Linux/macOS.

## Architecture

### Request flow (chat)

```
static/index.html → /api/chat or /api/chat_stream
  → app/api/chat.py
    → app/services/rag_agent_service.py  (RagAgentService, global singleton)
      → LangGraph create_agent wrapping ChatQwen (langchain_qwq)
      → Tools: retrieve_knowledge (Milvus) + get_current_time + MCP tools
      → MemorySaver checkpointer keyed by thread_id=session_id
      → SSE streaming via sse-starlette
```

### Request flow (AIOps)

```
/api/aiops (SSE)
  → app/api/aiops.py
    → app/services/aiops_service.py (AIOpsService, global singleton)
      → LangGraph StateGraph with nodes: planner → executor → replanner
      → State: input, plan (steps), past_steps (accumulated via operator.add), response
      → Each node calls ChatQwen directly with structured output (Pydantic models)
      → replanner decides: continue / replan / respond
      → Streaming via astream(stream_mode="updates")
```

### Key modules

- **`app/config.py`** — Single `Settings` class via pydantic-settings, reads `.env`. All config flows through the global `config` instance.
- **`app/core/llm_factory.py`** — Creates `ChatOpenAI` instances pointed at DashScope's OpenAI-compatible endpoint. Kept for reference; the actual services currently use `ChatQwen` from `langchain_qwq` directly instead.
- **`app/core/milvus_client.py`** — `MilvusClientManager` singleton managing the `biz` collection (id, vector, content, metadata). Handles connection, schema creation, index creation, dimension mismatch detection, and lifecycle. Also monkeys-patches `pymilvus.MilvusClient` to use the `"default"` connection alias for `langchain_milvus` compatibility.
- **`app/services/vector_store_manager.py`** — `VectorStoreManager` singleton wrapping `langchain_milvus.Milvus` for LangChain-compatible vector operations. Calls `milvus_manager.connect()` at import time to ensure the connection exists before LangChain tries to use it.
- **`app/services/aiops_service.py`** — `AIOpsService` singleton building and executing the Plan-Execute-Replan graph. `diagnose()` wraps `execute()` with a fixed AIOps task prompt that specifies the markdown report format.
- **`app/agent/mcp_client.py`** — Global MCP client singleton using `langchain_mcp_adapters.MultiServerMCPClient`. Configuration comes from `config.mcp_servers` (CLS on port 8003, monitor on port 8004). Includes a retry interceptor with exponential backoff.
- **`app/agent/aiops/`** — Plan-Execute-Replan node implementations. `planner.py` first queries the knowledge base for relevant docs, then generates a plan with structured output. `executor.py` pops the first step from the plan, runs it via LLM + ToolNode, and appends to past_steps. `replanner.py` uses structured output to decide continue/replan/respond with guardrails against infinite loops (max 8 steps, forced respond at 5+). `state.py` defines `PlanExecuteState` (input, plan, past_steps with operator.add, response).
- **`app/tools/`** — LangChain `@tool` definitions: `retrieve_knowledge` (RAG search via Milvus, returns `content_and_artifact`) and `get_current_time`.
- **`app/utils/logger.py`** — Configures Loguru globally. Console output (colored), file output to `logs/app_YYYY-MM-DD.log` with daily rotation, 7-day retention, zip compression, async writes.
- **`app/models/`** — Pydantic models for requests and responses. `ChatRequest` uses aliased fields (`Id`, `Question`) with `populate_by_name=True`.

### MCP servers

Two FastMCP servers run as separate processes:
- **`mcp_servers/cls_server.py`** — CLS log query service (port 8003)
- **`mcp_servers/monitor_server.py`** — Monitoring data service (port 8004)

Both use `fastmcp` (the library dependency) and are configured in `config.mcp_servers` as `streamable-http` transport.

### Vector store

Milvus collection `biz` with fields: `id` (VARCHAR primary key), `vector` (FLOAT_VECTOR, 1024-dim, IVF_FLAT index with L2 metric), `content` (VARCHAR), `metadata` (JSON). Documents uploaded via `/api/upload` are automatically split, embedded (DashScope text-embedding-v4), and indexed.

### Configuration

All configuration via `.env` file. Key variables:
- `DASHSCOPE_API_KEY` (required) — Aliyun DashScope API key
- `DASHSCOPE_MODEL` — LLM model (default: `qwen-max`)
- `MILVUS_HOST` / `MILVUS_PORT` — Milvus connection (default: localhost:19530)
- `RAG_TOP_K` — Number of retrieved documents (default: 3)
- MCP server URLs: `mcp_cls_url` / `mcp_monitor_url`

The `.env` file is gitignored; `.env.local` is also gitignored.

## Important implementation notes

- **Global singletons**: Services (`rag_agent_service`, `aiops_service`), MCP client, Milvus manager, and vector store manager are all module-level singletons. Be aware of import-time side effects — `vector_store_manager.py` calls `milvus_manager.connect()` at module load.
- **No test files exist yet** despite pytest configuration in `pyproject.toml`. The `tests/` directory is configured as `testpaths` but contains no Python files.
- **Python version**: `.python-version` says 3.13, `pyproject.toml` says `>=3.11,<3.14`.
- **Pre-commit hooks** are configured (ruff, black, isort, bandit, docformatter, mdformat, commitizen) but require `pre-commit install` to activate.
- **The `ChatQwen` model** from `langchain_qwq` is used directly throughout the codebase rather than going through `LLMFactory`. The factory (`ChatOpenAI` pointing at DashScope) exists but is unused by current services.
