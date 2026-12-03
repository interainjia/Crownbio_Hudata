/* =====================================================================
   HuData 数据库定期安全检查（措施 ⑨）—— 建议每周由 DBA 执行一次，或配置为 SQL Agent 作业并邮件发送结果
   只读查询，不修改任何设置。
   ===================================================================== */
SET NOCOUNT ON;
USE [master];
GO

PRINT '== 1. sysadmin / securityadmin / serveradmin 成员（应只有 DBA 账号与系统账号）==';
SELECT r.name AS server_role, m.name AS member, m.type_desc, m.is_disabled, m.create_date, m.modify_date
FROM sys.server_role_members rm
JOIN sys.server_principals r ON r.principal_id = rm.role_principal_id
JOIN sys.server_principals m ON m.principal_id = rm.member_principal_id
WHERE r.name IN ('sysadmin', 'securityadmin', 'serveradmin', 'setupadmin')
ORDER BY r.name, m.name;

PRINT '== 2. 最近 30 天新建或修改的登录名（逐个确认来源）==';
SELECT name, type_desc, is_disabled, create_date, modify_date, default_database_name
FROM sys.server_principals
WHERE type IN ('S', 'U', 'G') AND (create_date > DATEADD(DAY, -30, GETDATE()) OR modify_date > DATEADD(DAY, -30, GETDATE()))
ORDER BY create_date DESC;

PRINT '== 3. sa 状态（is_disabled 应为 1）==';
SELECT name, is_disabled, modify_date FROM sys.server_principals WHERE sid = 0x01;

PRINT '== 4. 近期使用 sa 或 sysadmin 账号的会话（来自默认跟踪/当前会话）==';
SELECT s.login_name, s.host_name, s.program_name, s.client_interface_name, s.login_time, c.client_net_address
FROM sys.dm_exec_sessions s
LEFT JOIN sys.dm_exec_connections c ON c.session_id = s.session_id
WHERE s.is_user_process = 1 AND (s.login_name = 'sa' OR IS_SRVROLEMEMBER('sysadmin', s.login_name) = 1);

PRINT '== 5. 危险配置（value_in_use 应为 0；clr strict security 应为 1）==';
SELECT name, value_in_use
FROM sys.configurations
WHERE name IN ('xp_cmdshell', 'Ole Automation Procedures', 'clr enabled', 'clr strict security',
               'external scripts enabled', 'Ad Hoc Distributed Queries', 'remote admin connections');

PRINT '== 6. 非微软签名的 CLR 程序集（应为空）==';
EXEC sp_MSforeachdb N'USE [?]; SELECT DB_NAME() AS db, name, permission_set_desc, create_date FROM sys.assemblies WHERE is_user_defined = 1;';

PRINT '== 7. SQL Agent 作业中调用 CmdExec / PowerShell 的步骤（确认均为已知作业）==';
SELECT j.name AS job_name, s.step_name, s.subsystem, j.date_created, j.date_modified, LEFT(s.command, 200) AS command
FROM msdb.dbo.sysjobs j
JOIN msdb.dbo.sysjobsteps s ON s.job_id = j.job_id
WHERE s.subsystem IN ('CmdExec', 'PowerShell', 'ActiveScripting')
ORDER BY j.date_modified DESC;

PRINT '== 8. 最近 30 天创建/修改的存储过程、触发器（排查被植入的后门对象）==';
USE [HuData];
SELECT o.type_desc, SCHEMA_NAME(o.schema_id) + '.' + o.name AS object_name, o.create_date, o.modify_date
FROM sys.objects o
WHERE o.type IN ('P', 'TR', 'FN', 'IF', 'TF', 'X') AND o.modify_date > DATEADD(DAY, -30, GETDATE())
ORDER BY o.modify_date DESC;

PRINT '== 9. HuData 库中 db_owner 成员（网站账号 hudata_app 不应在内）==';
SELECT r.name AS db_role, m.name AS member, m.type_desc
FROM sys.database_role_members rm
JOIN sys.database_principals r ON r.principal_id = rm.role_principal_id
JOIN sys.database_principals m ON m.principal_id = rm.member_principal_id
WHERE r.name IN ('db_owner', 'db_securityadmin', 'db_accessadmin', 'db_ddladmin');
GO
