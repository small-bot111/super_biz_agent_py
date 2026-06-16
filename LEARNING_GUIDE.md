---
tags:
  - learning
  - super-biz-agent
  - aiops
  - langchain
  - langgraph
  - rag
  - fastapi
  - 面试准备
created: 2026-05-21
---

# 🧠 SuperBizAgent 学习指南

> 从零吃透这个项目，覆盖全部技术栈，写到简历上能应对面试。

---

## 📑 目录

1. [[#🖥️ 项目概览|项目概览]]
2. [[#🗺️ 技术栈全景图|技术栈全景图]]
3. [[#🚀 动手跑起来|动手跑起来]]
4. [[#📖 逐层读懂代码|逐层读懂代码]]
	- [[#第一层：入口 — main.py|第一层：入口]]
	- [[#第二层：API 路由 — chat.py|第二层：API 路由]]
	- [[#第三层：RAG 服务 — rag_agent_service.py|第三层：RAG 服务]]
	- [[#第四层：知识库工具 — knowledge_tool.py|第四层：知识库工具]]
	- [[#第五层：向量存储 — milvus_client.py + vector_store_manager.py|第五层：向量存储]]
	- [[#第六层：AIOps 智能运维 — aiops_service.py + agent/aiops/|第六层：AIOps 智能运维]]
	- [[#第七层：MCP 客户端 — mcp_client.py|第七层：MCP 客户端]]
	- [[#第八层：配置与日志|第八层：配置与日志]]
5. [[#📝 简历写法|简历写法]]
6. [[#❓ 面试常见问题|面试常见问题]]

---

## 🖥️ 项目概览

> [!abstract] SuperBizAgent 是什么？
> 一个**企业级智能运维助手**。运维人员遇到服务器故障（CPU 飙高、磁盘满了、服务挂了），不用自己翻日志查监控，直接问它"帮我诊断当前系统有什么问题"，它自动调用日志查询、监控数据等工具，分析后生成诊断报告。

### 两大核心功能

| 功能 | 说明 | 技术实现 |
|:---|:---|:---|
| 💬 **智能问答（RAG）** | 把公司运维文档喂给它，基于文档回答问题 | LangChain Agent + Milvus 向量检索 |
| 🔧 **自动诊断（AIOps）** | 自动调用工具，像人类专家一样逐步排查故障 | LangGraph Plan-Execute-Replan |

---

## 🗺️ 技术栈全景图

| 技术                      | 一句话解释                 | 在项目里的角色                   |
| :---------------------- | :-------------------- | :------------------------ |
| **FastAPI**             | Python 高性能异步 Web 框架   | 提供 REST API，自带 Swagger 文档 |
| **LangChain**           | LLM 应用开发框架            | 统一调用 LLM、管理工具、处理消息历史      |
| **LangGraph**           | LLM Agent 状态机框架       | 控制 Agent 流程：规划 → 执行 → 评估  |
| **RAG**                 | 检索增强生成                | 文档向量化存储，提问时先检索再回答         |
| **Milvus**              | 开源向量数据库               | 存储文档向量，支持语义相似度搜索          |
| **SSE**                 | 服务端推送技术               | AI 回答实时逐字推送到前端            |
| **Plan-Execute-Replan** | Agent 设计模式            | 制定诊断计划 → 逐步执行 → 动态调整      |
| **MCP**                 | 模型上下文协议（Anthropic 发布） | 标准化 LLM 调用外部工具的方式         |
| **DashScope / 通义千问**    | 阿里云大模型服务              | LLM 推理 + 文本向量化（Embedding） |
| **Pydantic v2**         | Python 数据校验库          | 定义请求/响应结构，自动校验和序列化        |
| **Loguru**              | Python 日志库            | 结构化日志，按天轮转，自动压缩           |
| **uv**                  | Rust 写的 Python 包管理器   | 替代 pip，依赖解析快 10-100 倍     |

---

## 🚀 动手跑起来

### 前置条件

- [x] Python ≥ 3.11
- [ ] Docker Desktop 已安装并运行（Milvus 需要）
- [ ] 阿里云 DashScope API Key → [注册获取](https://dashscope.aliyun.com/)

### 启动步骤

```bash
# 1. 创建虚拟环境并安装依赖
pip install uv
uv venv
.venv\Scripts\activate    # Windows
# source .venv/bin/activate  # macOS/Linux
uv pip install -e ".[dev]"

# 2. 编辑 .env，填入 DASHSCOPE_API_KEY
notepad .env

# 3. 启动 Milvus 向量数据库
docker compose -f vector-database.yml up -d

# 4. 启动 MCP 工具服务（新开两个终端）
python mcp_servers/cls_server.py      # 日志查询服务 → :8003
python mcp_servers/monitor_server.py  # 监控数据服务 → :8004

# 5. 启动主服务
uvicorn app.main:app --reload --host 0.0.0.0 --port 9900
```

> [!tip] 一键启动
> Windows 用户可直接双击 `start-windows.bat`

### 启动后访问

| 地址 | 内容 |
|:---|:---|
| `http://localhost:9900` | Web 聊天界面 |
| `http://localhost:9900/docs` | FastAPI 自动生成的 Swagger API 文档 |
| `http://localhost:9900/api/health` | 健康检查接口 |

---

## 📖 逐层读懂代码

> [!note] 阅读策略
> 按 **"一次 HTTP 请求的数据流"** 顺序阅读，理解从收到请求到返回响应的全过程。

---

### 第一层：入口 — main.py

📄 `app/main.py`

```python
# 应用生命周期管理
@asynccontextmanager
async def lifespan(app: FastAPI):
    # 启动时：连接 Milvus
    milvus_manager.connect()
    yield
    # 关闭时：断开 Milvus
    milvus_manager.close()

# 创建 FastAPI 应用
app = FastAPI(title="SuperBizAgent", lifespan=lifespan)

# 注册 4 个路由模块
app.include_router(health.router, tags=["健康检查"])
app.include_router(chat.router, prefix="/api", tags=["对话"])
app.include_router(file.router, prefix="/api", tags=["文件管理"])
app.include_router(aiops.router, prefix="/api", tags=["AIOps智能运维"])

# 托管前端静态文件
app.mount("/static", StaticFiles(directory="static"), name="static")
```

> [!info] 你需要理解
> - `lifespan` 是 ASGI 标准的生命周期管理，替代了旧版 `@app.on_event("startup")` / `@app.on_event("shutdown")`。它是 context manager，`yield` 之前是启动逻辑，之后是关闭逻辑。
> - FastAPI 用 `include_router` 把不同功能模块的路由注册到主应用，每个模块是一个 `APIRouter`。
> - `StaticFiles` 把 `static/` 目录下的 HTML/JS/CSS 直接暴露为 Web 页面。

---

### 第二层：API 路由 — chat.py

📄 `app/api/chat.py`

定义了两个核心接口：

```python
@router.post("/chat")        # 普通对话：等 AI 完整回答后一次性返回
async def chat(request: ChatRequest):
    answer = await rag_agent_service.query(request.question, session_id=request.id)
    return {"code": 200, "data": {"answer": answer}}

@router.post("/chat_stream") # 流式对话：AI 生成一个字就推送一个字
async def chat_stream(request: ChatRequest):
    async def event_generator():
        async for chunk in rag_agent_service.query_stream(question, session_id):
            yield {"event": "message", "data": json.dumps(chunk)}
    return EventSourceResponse(event_generator())
```

#### SSE 是什么？

| | SSE | WebSocket |
|:---|:---|:---|
| 方向 | 单向：服务器 → 客户端 | 双向：互相发送 |
| 协议 | 纯 HTTP | 升级为 `ws://` 协议 |
| 自动重连 | 浏览器内置支持 | 需手动实现 |
| 适用场景 | AI 流式输出、股票推送 | 聊天室、协作编辑 |

> [!tip] AI 场景用 SSE 就够了
> 用户发问题是一次 HTTP POST，AI 回复用 SSE 流式推送。`EventSourceResponse`（来自 `sse-starlette` 库）把 async generator 的每个 `yield` 转换成一个 SSE 事件。

---

### 第三层：RAG 服务 — rag_agent_service.py

📄 `app/services/rag_agent_service.py` — **整个项目最核心的文件。**

#### 什么是 Agent？

```mermaid
flowchart LR
    A[👤 用户提问] --> B[🧠 LLM 思考]
    B --> C{需要什么信息?}
    C --> D[🔧 调用工具<br/>查资料/查日志/查时间]
    D --> E[📥 拿到工具返回结果]
    E --> B
    B --> F[💬 基于结果生成回答]
```

> [!important] Agent = 思考 → 行动 → 观察 → 回答
> 传统方式：用户问 AI → AI 直接回答（可能胡说八道）
> Agent 方式：AI 判断需要什么信息 → 调用工具获取 → 基于结果回答

#### 代码结构

```python
class RagAgentService:
    def __init__(self):
        self.model = ChatQwen(model="qwen-max", streaming=True)   # 大模型
        self.tools = [retrieve_knowledge, get_current_time]       # 本地工具
        self.checkpointer = MemorySaver()                          # 记忆管理

    async def _initialize_agent(self):
        mcp_client = await get_mcp_client_with_retry()
        mcp_tools = await mcp_client.get_tools()      # 加载 MCP 远程工具
        all_tools = self.tools + mcp_tools
        self.agent = create_agent(self.model, tools=all_tools,
                                  checkpointer=self.checkpointer)
```

#### 消息修剪中间件

```python
def trim_messages_middleware(state):
    """当消息超过 7 条时，保留第一条（SystemMessage）+ 最近 6 条"""
    if len(messages) <= 7:
        return None  # 不需要修剪
    new_messages = [first_msg] + recent_messages[-6:]
    return {"messages": [RemoveMessage(id=REMOVE_ALL_MESSAGES), *new_messages]}
```

> [!warning] 为什么要修剪？
> LLM 上下文窗口有限且按 token 计费。长对话会超出窗口或花太多钱。修剪策略：保留 **角色设定 + 最近的对话**。

#### 流式查询流程

```python
async def query_stream(self, question, session_id):
    messages = [SystemMessage(content=系统提示词), HumanMessage(content=用户问题)]
    config = {"configurable": {"thread_id": session_id}}  # session_id 用于持久化

    async for token, metadata in self.agent.astream(
        input={"messages": messages}, config=config, stream_mode="messages"
    ):
        yield {"type": "content", "data": text_content}
    yield {"type": "complete"}
```

| 参数 | 作用 |
|:---|:---|
| `configurable.thread_id` | MemorySaver 用这个 ID 区分不同会话，同一 thread_id 的对话历史会被记住 |
| `stream_mode="messages"` | 流式返回 LLM 生成的消息，可拿到 token 级别的增量内容 |

> [!question] 面试高频：LLM 流式输出是怎么实现的？
> LLM 逐 token（约等于逐字）生成文字，不用等整段话生成完：
> 1. FastAPI 用 SSE 协议（`text/event-stream`）
> 2. `rag_agent_service` 用 LangGraph 的 `astream` 逐 token yield
> 3. 前后端通过 **async generator + EventSourceResponse** 串联成流式管道

---

### 第四层：知识库工具 — knowledge_tool.py

📄 `app/tools/knowledge_tool.py` — 这就是 **RAG 的 "R"**（检索 Retrieval）。

#### RAG 完整流程

```mermaid
flowchart TD
    subgraph 写入
        A[📄 上传文档] --> B[✂️ 文本分割]
        B --> C[🧮 向量化]
        C --> D[(Milvus 向量数据库)]
    end

    subgraph 查询
        E[❓ 用户提问] --> F[🧮 问题向量化]
        F --> G[🔍 相似度搜索<br/>找 top-3 最相关文档]
        G --> H[📋 检索到的文档作为上下文]
        H --> I[🤖 LLM 生成回答]
    end

    D -.-> G
```

#### 关键代码

```python
@tool(response_format="content_and_artifact")
def retrieve_knowledge(query: str) -> Tuple[str, List[Document]]:
    vector_store = vector_store_manager.get_vector_store()
    retriever = vector_store.as_retriever(search_kwargs={"k": config.rag_top_k})
    docs = retriever.invoke(query)          # 执行向量相似度搜索
    context = format_docs(docs)             # 格式化为上下文文本
    return context, docs
```

> [!question] Embedding 是什么？为什么能比较"语义相似度"？
> Embedding 模型（这里用阿里云 `text-embedding-v4`）把任意长度的文本映射为固定维度（1024 维）的浮点向量。训练时，语义相近的文本被映射到向量空间中相近的位置。
>
> 比如 **"CPU 使用率过高"** 和 **"处理器负载过大"** 经 Embedding 后的向量距离很近，而和 **"今天天气不错"** 的向量距离很远。

> [!info] `response_format="content_and_artifact"` 是什么意思？
> LangChain `@tool` 装饰器参数。工具返回两个东西：
> - **content**（`str`）→ 喂给 LLM 看的格式化上下文文本
> - **artifact**（`List[Document]`）→ 原始 Document 对象，程序后续可再用

---

### 第五层：向量存储 — milvus_client.py + vector_store_manager.py

📄 `app/core/milvus_client.py`、`app/services/vector_store_manager.py`

#### Milvus Collection 结构

> [!note] Milvus 概念 vs 关系型数据库

| Milvus 概念        | MySQL 类比          | 本项目定义            |     |
| :--------------- | :---------------- | :--------------- | --- |
| Collection       | Table             | `biz`            |     |
| Field `id`       | 主键 VARCHAR(100)   | 文档唯一 ID（UUID）    |     |
| Field `vector`   | 向量列 FLOAT[1024]   | 文本的 Embedding 向量 |     |
| Field `content`  | 文本列 VARCHAR(8000) | 文档原始文本内容         |     |
| Field `metadata` | JSON 列            | 文件名、标题、来源等元信息    |     |
| Index IVF_FLAT   | 数据库索引             | 向量索引，加速近似最近邻搜索   |     |
|                  |                   |                  |     |
|                  |                   |                  |     |
|                  |                   |                  |     |

#### 索引类型：IVF_FLAT

- **IVF**（Inverted File）：先把所有向量聚类成 128 个簇（`nlist=128`），搜索时只查最近的几个簇
- **FLAT**：在命中的簇内暴力计算精确距离
- **效果**：比全量暴力搜索快很多，精度损失很小

#### 向量维度匹配检查

```python
# milvus_client.py 的 connect() 中有一段重要逻辑：
existing_dim = vector_field.params['dim']      # 现有 collection 的维度
if existing_dim != self.VECTOR_DIM:            # 和配置的 1024 比较
    utility.drop_collection(self.COLLECTION_NAME)  # 不匹配就删了重建
    self._create_collection()
```

> [!warning] 为什么需要这个检查？
> 不同 Embedding 模型输出的维度不同。如果之前用 768 维模型，后来换成 1024 维的 `text-embedding-v4`，旧数据必须删掉重建，否则维度不匹配。

#### Monkey Patch

```python
def _patch_pymilvus_milvus_client_orm_alias():
    """langchain_milvus 创建的 MilvusClient 使用了未注册的连接别名，
    强制让它使用 'default' 别名，否则会抛 ConnectionNotExistException"""
    _orig_init = MilvusClient.__init__
    def _wrapped_init(self, *args, **kwargs):
        _orig_init(self, *args, **kwargs)
        self._using = "default"
    MilvusClient.__init__ = _wrapped_init
```

> [!info] 面试点：什么是 Monkey Patch？
> Python 动态特性的一种应用——**在运行时替换类的方法**。适合修复第三方库的 bug 而不需要 fork。副作用是全局生效，可能影响其他代码。

---

### 第六层：AIOps 智能运维 — aiops_service.py + agent/aiops/

让 AI 像人类运维专家一样**逐步排查故障**。

📄 `app/services/aiops_service.py`、`app/agent/aiops/`

#### Plan-Execute-Replan 模式

这是 LangGraph 官方教程中的经典 Agent 设计模式：

```mermaid
flowchart TD
    P[🧠 PLANNER<br/>制定诊断计划] --> E[⚡ EXECUTOR<br/>执行当前步骤]
    E --> R[🔄 REPLANNER<br/>评估结果并决定]
    R -->|继续执行| E
    R -->|调整计划| E
    R -->|信息充分| D[📋 生成诊断报告]
```

#### 状态定义

```python
class PlanExecuteState(TypedDict):
    input: str                              # 用户输入的任务描述
    plan: List[str]                         # 待执行的步骤列表
    past_steps: Annotated[List[tuple], operator.add]  # 已完成的步骤（追加式累加）
    response: str                           # 最终报告
```

> [!important] 关键设计：`operator.add`
> `past_steps` 用 `Annotated[..., operator.add]` 标注，表示每次更新不是替换而是**追加**。当 executor 返回 `{"past_steps": [(step, result)]}` 时，LangGraph 自动把这个元组追加到已有列表后面。

#### 三个节点详解

**🧠 Planner — 制定计划**
1. 先调用 `retrieve_knowledge` 查知识库，看有没有相关经验文档
2. 获取所有可用工具列表（本地 + MCP）
3. 用 ChatQwen + 结构化输出（Pydantic `Plan` 模型）生成步骤列表

```python
class Plan(BaseModel):
    steps: List[str]  # LLM 生成的步骤列表
```

**⚡ Executor — 执行步骤**
1. 取出 `plan[0]`（第一个待执行步骤）
2. 把步骤描述发给 LLM
3. LLM 决定调工具 → 调工具 → 拿到结果 → 生成回答
4. 返回 `{"plan": plan[1:], "past_steps": [(步骤, 结果)]}`

**🔄 Replanner — 评估调整**

```python
class Act(BaseModel):
    action: str          # "continue" | "replan" | "respond"
    new_steps: List[str] # action="replan" 时的新步骤
```

| 决策 | 条件 | 行为 |
|:---|:---|:---|
| `respond` | 信息已足够 | 生成最终诊断报告 |
| `continue` | 计划合理 | 继续执行下一个步骤 |
| `replan` | 计划需要调整 | 替换剩余步骤 |

> [!warning] 防止无限循环的保护机制
> - 已执行 **≥ 5 步**时禁止 replan
> - 已执行 **≥ 8 步**时强制 respond

> [!tip] 面试点：Prompt Engineering 的体现
> `diagnose()` 方法传了一个很长的固定 prompt，要求 LLM 生成指定格式的 Markdown 报告：
> - 📋 活跃告警清单（表格）
> - 🔍 每条告警的根因分析（证据 + 结论）
> - 🛠️ 处理方案和执行建议
> - 📊 整体评估和风险评估
>
> 通过 **详细输出格式约束 + 结构化输出（Pydantic）**，让 LLM 生成可预测、可程序化处理的结果。

---

### 第七层：MCP 客户端 — mcp_client.py

📄 `app/agent/mcp_client.py`

#### MCP（Model Context Protocol）是什么？

MCP 是 Anthropic 发布的开放协议，定义了 LLM 调用外部工具的**标准接口**。可以理解为 **"AI 工具的 USB 协议"**——不管是查日志、查数据库、调 API，都遵循同一套规范。

```mermaid
flowchart LR
    subgraph 主服务
        A[LangChain Agent]
    end

    A <-->|MCP 协议<br/>HTTP/SSE| B[CLS 日志服务<br/>:8003]
    A <-->|MCP 协议<br/>HTTP/SSE| C[Monitor 监控服务<br/>:8004]
```

主服务通过 MCP Client 连接两个 MCP Server，拿到它们提供的工具列表，Agent 就能调用这些"远程工具"。

#### 全局单例 + 延迟初始化

```python
_mcp_client: Optional[MultiServerMCPClient] = None  # 全局变量

async def get_mcp_client():
    global _mcp_client
    if _mcp_client is None:
        _mcp_client = MultiServerMCPClient(config.mcp_servers)
    return _mcp_client
```

> [!info] 为什么用单例？
> `MultiServerMCPClient` 初始化时就会连接远程 MCP 服务，多次创建会建立重复连接。全局单例确保整个应用生命周期内只连接一次。

#### 重试拦截器

```python
async def retry_interceptor(request, handler, max_retries=3):
    for attempt in range(max_retries):
        try:
            return await handler(request)
        except Exception as e:
            wait_time = delay * (2 ** attempt)  # 指数退避：1s → 2s → 4s
            await asyncio.sleep(wait_time)
    return CallToolResult(isError=True)  # 全部失败后返回错误结果，不抛异常
```

> [!tip] 设计要点
> - 最多重试 **3 次**
> - **指数退避**（exponential backoff）：避免频繁重试加重系统负担
> - 全部失败后**返回错误结果而非抛异常**——防止一个工具调用失败导致整个 Agent 崩溃

---

### 第八层：配置与日志

#### 配置管理 — config.py

```python
class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env")  # 从 .env 文件读取

    dashscope_api_key: str = ""     # 阿里云 API Key
    milvus_host: str = "localhost"  # Milvus 地址
    milvus_port: int = 19530        # Milvus 端口
    rag_top_k: int = 3              # RAG 检索数量
    chunk_max_size: int = 800       # 文档分块大小
```

> [!info] `pydantic-settings` 的优势
> `BaseSettings` 自动从环境变量和 `.env` 文件加载配置。类型注解 `str`、`int`、`bool` 会自动完成类型转换和校验。不用手动 `os.getenv` + 类型转换。

#### 日志系统 — logger.py

```python
logger.add(sys.stdout, colorize=True, level="INFO")          # 控制台输出（带颜色）
logger.add("logs/app_{time:YYYY-MM-DD}.log",                 # 文件输出
           rotation="00:00",       # 每天 0 点切新文件
           retention="7 days",     # 保留 7 天
           compression="zip",      # 过期日志压缩为 zip
           enqueue=True)           # 异步写入，不阻塞主线程
```

> [!info] Loguru vs 标准库 logging
> Loguru 开箱即用，不需要配置 handler/formatter，支持**彩色输出**、**自动轮转**、**异步写入**、**异常自动美化**。

---

## 📝 简历写法

### 项目名称

**SuperBizAgent — 基于 LangChain/LangGraph 的企业级智能运维系统**

### 项目描述（2-3 句话）

基于 FastAPI + LangChain + LangGraph 构建的智能运维助手，集成 RAG 知识库问答和 Plan-Execute-Replan 自动故障诊断能力，支持流式对话和多工具调用。

### 技术亮点（挑 3-4 个写）

- 使用 **LangGraph Agent** 实现工具调用和对话管理，支持流式 **SSE** 输出
- 基于 **Milvus 向量数据库** 实现 **RAG** 检索增强生成，提升回答准确性和时效性
- 采用 **Plan-Execute-Replan** 模式设计 AIOps 自动诊断流程，支持动态调整诊断计划
- 集成 **MCP 协议** 实现标准化工具接入，通过重试拦截器保证工具调用可靠性

### 技术栈关键词

`Python` `FastAPI` `LangChain` `LangGraph` `RAG` `Milvus` `SSE` `MCP` `Pydantic` `Docker` `通义千问`

---

## ❓ 面试常见问题

> [!question] Q1：什么是 RAG？为什么需要它？
> LLM 有两个问题：**知识有截止日期**（训练数据是几年前的）、**容易幻觉**（编造不存在的事实）。
>
> RAG 把外部知识库的文档向量化存起来，用户提问时先语义搜索相关文档，把文档内容作为上下文一起发给 LLM。这样 LLM 就能基于最新的、私有的知识回答问题。

---

> [!question] Q2：Agent 和普通 LLM 调用的区别？
> - **普通调用**：用户提问 → LLM 回答（一问一答）
> - **Agent**：用户提问 → LLM 思考需要什么信息 → 调用工具获取信息 → 拿到结果后继续思考 → 可能再调工具 → 最终给出回答
>
> Agent 是一个**自主决策循环**，LLM 扮演"大脑"，工具是"手脚"。

---

> [!question] Q3：LangGraph 和 LangChain 是什么关系？
> LangChain 提供基础组件（LLM 调用、工具定义、消息管理），LangGraph 在其上提供**状态机 / 图执行引擎**。
>
> 简单场景用 LangChain 就行，复杂的多步骤 Agent 流程（比如 Plan-Execute-Replan）需要 LangGraph 来编排。

---

> [!question] Q4：流式输出（SSE）是怎么实现的？
> 全链路流式：
> 1. LLM 生成是**逐 token** 的（每生成一个字就输出）
> 2. LangGraph `astream(stream_mode="messages")` 捕获这些 token
> 3. Python **async generator**（`yield`）逐块传递
> 4. FastAPI **EventSourceResponse** 包装为 SSE 格式
> 5. 前端 **EventSource** API 接收并逐步渲染

---

> [!question] Q5：向量数据库和传统数据库的区别？
> - **传统数据库**：精确匹配（`WHERE name = 'CPU'`）
> - **向量数据库**：语义相似度搜索（"CPU 过高" 能搜到 "处理器负载过大"）
>
> 底层是 ANN（近似最近邻）算法，在 1024 维空间中找距离最近的向量。

---

> [!question] Q6：MCP 协议解决了什么问题？
> 在 MCP 出现之前，每个 LLM 应用都要自己写工具适配层。MCP 定义了标准接口：**工具发现**（列出有哪些工具）、**工具调用**（传参并获取结果）。只要服务端实现 MCP 协议，任何 MCP 客户端都能对接，类似于 REST API 之于 Web 服务。

---

> [!question] Q7：Plan-Execute-Replan 相比一次性 Prompt 有什么优势？
> 一次性 Prompt 让 LLM 直接输出诊断结论，容易遗漏关键步骤或过早下结论。
>
> Plan-Execute-Replan 强制 LLM **先规划再执行**，每执行一步评估结果，发现问题及时调整计划。这更接近人类专家的排查思路，诊断质量更高。

---

> [!question] Q8：为什么要做消息修剪（trim_messages）？
> LLM 按 token 计费，且有上下文窗口限制。长对话会超出窗口（被截断丢信息）或花太多钱。
>
> 保留 **"系统提示词 + 最近几轮对话"** 的修剪策略既省成本又保持对话连贯性。

---

## 🎯 建议的学习路线

```mermaid
flowchart LR
    A[1. 🚀 先跑起来] --> B[2. 📖 跟着数据流读代码]
    B --> C[3. ✏️ 动手改一改]
    C --> D[4. 🎤 准备面试问答]
    D --> E[5. 📝 写进简历]
```

1. **先跑起来** — 按 [[#🚀 动手跑起来]] 启动项目，访问 `/docs` 看看有哪些 API
2. **跟着数据流读代码** — 按 [[#📖 逐层读懂代码]] 从第一层读到第八层
3. **动手改一改** — 比如修改系统提示词让 Agent 用不同风格回答
4. **准备面试** — 把 [[#❓ 面试常见问题]] 用自己的话过一遍
5. **写进简历** — 用 [[#📝 简历写法]] 的描述，面试官问的时候能讲清楚架构
