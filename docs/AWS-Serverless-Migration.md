# HuData 迁移到 AWS Serverless 方案

| 项目 | 内容 |
|---|---|
| 状态 | 草案，待评审 |
| 日期 | 2026-12-22 |
| 已定方向 | Lambda + API Gateway + S3 + SQS |
| 依据 | 仓库代码静态分析、AWS 官方文档；**尚未做迁移验证** |

## 1. 结论

- 现有系统是 .NET Framework 4.8.1 + WebForms，不能直接运行在 Lambda 的 .NET 托管运行时上。**后端需要用 .NET 10 重写**，业务 SQL 和 Model 可以大部分沿用。
- 首期保留 SQL Server（RDS），不同时换库。
- 新旧系统并行，按业务域逐步切换，不做一次性切换。
- 验收重点是接口结果一致，以及站点权限隔离（CBSD / CBSG / CBNC / CBUK）不退化。

首期不包含：更换数据库引擎、重做界面、新增业务功能。

## 2. 现状与工作量

### 2.1 接口

| 文件 | 行数 | `?M=` 分支 | 主要内容 |
|---|---:|---:|---|
| `Person.ashx.cs` | 7448 | 85 | 各业务的保存、删除、下拉数据 |
| `Getdatagrid.ashx.cs` | 4917 | 41 | 列表查询 |
| `importDB.ashx.cs` | 4847 | 10 | 导入；另按 `Tablename` 参数分发多种导入 |
| `GetGenedata.ashx.cs` | 967 | 15 | 自动完成、位置树、模型树 |
| `userLogin.ashx.cs` | 756 | 9 | 登录、注册、重置密码 |
| `UserFunction.ashx.cs` | 432 | 10 | 用户、角色、导出 |
| `ProjectConsultingApi.ashx.cs` | 293 | 4 | 项目咨询 |
| `GetHighCharts.ashx.cs` | 132 | 1 | 图表 |
| `Logout1.ashx.cs` | 89 | 1 | 注销 |
| **合计** | | **176** | |

另有 `HudataController.cs`（1600 行）对外提供 `SaveRequest`、`importAnimalInfo`、`getAnimalBooking`、`getDropdownlist`、`saveAnimalBooking`，调用方在仓库之外，迁移前需逐一确认。

### 2.2 页面

共 40 个 `.aspx`，后台代码 6176 行。较重的有 `Workload`（908 行）、`PDXmodelInfo`（562）、`AnimalTree`（556）、`Request2`（474）、`RoleFunction`（362）。前端已大量用 jQuery AJAX 调用 `.ashx`，JS 可以部分保留。

### 2.3 必须改造的耦合点

| 现状 | 问题 | 改造 |
|---|---|---|
| `CacheHelper` 从 Session 取当前用户，下层代码也依赖它 | Lambda 没有 Session | 改为注入当前用户上下文 |
| Session 存放列表数据（如 `dgModelInfo`） | 实例间不共享 | 按相同条件重新查询，导出时也重新校验权限 |
| `ImportJobManager` 用静态字典、进程内锁和后台线程 | 多实例下进度丢失、防重复失效 | SQS + 任务表 + 数据库锁 |
| 上传文件写本地磁盘 | 本地磁盘不持久 | S3 |
| EnterpriseLibrary、`TransactionScope` | 旧库需替换，事务行为需验证 | `Microsoft.Data.SqlClient`，单连接事务 |
| Aspose.Cells 5.3.1、iTextSharp、OpenFlashChart、Web 图表控件、Office Interop、`BinaryFormatter` | 不兼容或已过时 | 升级、替换或删除；Aspose 需确认授权 |
| LDAP 登录回退 | 依赖到域控的网络 | 优先只保留 SSO |
| `DateTime.Now`（业务代码中约 69 行） | Lambda 默认使用 UTC | 统一时区处理，避免日期偏移 |

## 3. 目标架构

```mermaid
flowchart LR
    U[用户浏览器] --> CF[CloudFront + WAF]
    CF --> S3W[S3 静态页面]
    CF --> AG[API Gateway]
    EXT[外部系统] --> AG
    AG --> L[Lambda 业务接口<br/>.NET 10]
    U -- 预签名地址直传/直下 --> S3F[S3 文件]
    L --> P[RDS Proxy]
    P --> DB[(RDS for SQL Server)]
    L --> Q[SQS 导入队列]
    Q --> W[导入 Lambda / Fargate]
    Q -. 多次失败 .-> DLQ[死信队列]
    W --> S3F
    W --> P
    L --> SM[Secrets Manager]
    L --> UC[公司 SSO / Microsoft Graph]
```

### 3.1 关键设计

**函数划分。** 每个业务域一个 ASP.NET Core 应用，部署为一个 Lambda，不把 176 个分支拆成 176 个函数。同一套代码也能放进容器，留有退路。

| 函数 | 范围 |
|---|---|
| `identity` | 登录、用户、角色权限 |
| `project` | Request、Booking、Monitor、Study、Consulting |
| `model-animal` | PDX 模型、动物、模型树、Husbandry |
| `tissue` | Specimen Stocks、Tissue Withdraw、Locations、Storage Maps |
| `validation` | New Model、Validation、Routine Maintain、Revival 等 |
| `import` | 导入执行（由 SQS 触发） |
| `external-api` | 供外部系统调用的接口 |

**登录与权限。** 校验公司 SSO 的 `identity_token` 后签发短期 token，放在 HttpOnly、Secure Cookie 中，并加 CSRF 防护。token 只存用户标识；角色和站点范围在服务端查询，权限调整才能及时生效。`SiteScope` 的规则移到公共层，查询、写入、导出、导入都必须经过它。

**导入。**
1. 前端取得 S3 预签名地址并直传文件。
2. 接口校验权限、创建任务记录、发送 SQS 消息，立即返回任务 ID。
3. 导入程序校验文件（沿用 `SafeUpload` 的规则）、写库、更新进度。
4. 前端按任务 ID 轮询，只有发起人可以查询。

SQS 可能重复投递，因此导入必须可以安全重跑：以任务 ID 去重，数据写入放在事务或暂存表中，预警邮件单独记录发送状态。目前只有 `AnimalInfo(update)` 和 `AnimalInfo(logs)` 是后台执行，其他导入仍是同步的，超过网关时限的都要改为异步。

**数据库连接。** 限制 Lambda 并发，并通过 RDS Proxy 复用连接。

### 3.2 影响设计的 AWS 限制

2026-12-22 查自 AWS 官方文档，实施前需按所选区域复核。

| 限制 | 数值 | 对应设计 |
|---|---|---|
| HTTP API 集成超时 | 30 秒 | 慢操作改异步，慢查询先优化 |
| HTTP API 请求体 | 10 MB | 文件走 S3（现有上限约 130 MB） |
| Lambda 同步请求/响应 | 各 6 MB | 列表强制分页，导出走 S3 |
| Lambda 运行时长 | 30 分钟 | 导入超过此时长则拆分或改用 Fargate |
| SQS 可见性超时 | 建议至少为函数超时的 6 倍 | 函数设 30 分钟时，队列设 3 小时 |
| RDS Proxy | 不支持 AD 认证连接，也不支持 SQL Server 2025 | 使用 SQL 账号，版本选 2022 或更早的受支持版本 |
| RDS Proxy 下的 `@@IDENTITY` | 跨语句取值可能不准 | `DALObject.cs` 目前与 INSERT 同批执行，须保持；建议改用 `SCOPE_IDENTITY()` |

## 4. 实施阶段

每个阶段达到完成标准后再进入下一阶段。

| 阶段 | 工作 | 完成标准 |
|---|---|---|
| 0. 准备 | 确定第 7 节事项；开通账号、VPC、内网连接；用 IaC 建环境；建 CI/CD 和脱敏测试库 | 测试 Lambda 能访问数据库、SSO 和 Graph |
| 1. 基线 | 录制旧接口的请求和响应；统计接口使用量、导入耗时；清理无人使用的接口 | 首批接口有可重复执行的比对用例 |
| 2. 试点 | 迁移 `ProjectConsulting`：查询、保存、删除、Excel 导入 4 个接口及页面 | 结果与旧系统一致，性能、成本可接受，能一键切回 |
| 3. 公共层 | 数据访问、用户上下文、`SiteScope`、取号、邮件、日志、文件 | 站点权限用例全部通过 |
| 4. 查询 | 迁移 `Getdatagrid`、`GetGenedata` 和导出 | 各角色看到的数据与旧系统一致 |
| 5. 写入 | 按业务域迁移 `Person` 的保存、删除及相关页面 | 写入后的数据库结果一致 |
| 6. 导入 | 逐种迁移导入 | 重复执行、中途失败、并发提交均通过测试 |
| 7. 收尾 | 迁移用户管理、登录和外部接口；旧站只读观察后下线 | 旧站无流量，回退期结束 |

### 4.1 并行与回退

- 首期新旧系统**共用同一个数据库**，不做双写。数据库改动只增不删，保证旧系统仍能运行。
- 数据库迁到 RDS 是一次独立切换：提前演练，停机同步并校验，保留回退方案。
- 新旧系统都认可同一份登录状态，用户不需要登录两次。
- 按页面切换入口；出现问题时把该页面切回旧系统。
- 同一种导入在任何时候只能由一个系统执行。

## 5. 测试与验收

- **接口比对：** 同一账号、同一参数分别调用新旧接口，比较行数、字段和值。
- **写入比对：** 在两份相同的测试库上执行，比较受影响的表。
- **权限：** 把 `Deploy/Scripts/SiteScopeTests` 现有 169 项检查移植到新系统，并增加接口级用例，覆盖直接调用接口越权读取、修改、导出、导入。
- **导入：** 覆盖大文件、错误文件、重复消息、中途失败和并发提交。
- **性能：** 测量冷启动、常用列表响应时间和数据库连接数。
- **安全：** 检查匿名访问、token 过期、文件类型、S3 公开访问和密钥泄露。

## 6. 主要风险

| 风险 | 影响 | 应对 |
|---|---|---|
| 权限规则遗漏 | 跨站点数据泄露或误改 | 公共层统一校验，权限用例作为上线门槛 |
| `SeqNoRule.NextSerial` 先查后写，未见加锁 | 并发时编号重复 | 改为单条原子更新并加唯一约束；**建议现有系统先修** |
| 隐藏的业务规则未被发现 | 新旧结果不一致 | 先录制基线，再迁移 |
| 导入重复执行 | 重复数据、重复邮件 | 幂等设计、任务表、死信队列告警 |
| 内网或跨境访问不稳定 | 登录失败、响应慢 | 阶段 0 先验证网络 |
| 并行期间旧系统仍在改需求 | 两边不一致 | 已迁移的模块只在新系统修改 |
| 成本超出预期 | 预算压力 | 试点后按实测流量估算；RDS、RDS Proxy、NAT、专线/VPN 都是持续费用 |

## 7. 待决事项

| # | 问题 | 建议 | 负责人 | 结论 |
|---|---|---|---|---|
| 1 | 部署在哪个 AWS 区域？数据能否跨境？ | 先由法务/合规确认；中国区须另行核对服务可用性 | 待定 | |
| 2 | 能否接受 RDS？它不是严格的 serverless | 接受；换库会显著扩大范围 | 待定 | |
| 3 | 能否取消 LDAP 回退，只用 SSO？ | 取消，但需保留外部用户的本地登录 | 待定 | |
| 4 | 是否允许新旧系统并行？ | 允许 | 待定 | |
| 5 | 外部接口有哪些调用方？ | 列出系统和联系人 | 待定 | |
| 6 | 单次导入最长耗时、最大文件是多少？ | 从生产日志统计 | 待定 | |
| 7 | 可接受的停机时间和恢复目标？ | 由业务方确认 | 待定 | |

## 8. 下一步

1. 评审本方案，确定第 7 节的第 1、2 项。
2. 修复现有系统的取号并发问题。
3. 录制 `ProjectConsulting` 的接口基线。
4. 建立 .NET 10 项目骨架并开始试点。

## 参考

- [Lambda 运行时](https://docs.aws.amazon.com/lambda/latest/dg/lambda-runtimes.html)
- [Lambda 限制](https://docs.aws.amazon.com/lambda/latest/dg/gettingstarted-limits.html)
- [Lambda 与 SQS](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-configure.html)
- [HTTP API 限制](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-quotas.html)
- [RDS Proxy](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-proxy.html)
