/* =====================================================================
   HuData 数据库加固脚本（措施 ⑦ ⑧）—— 由 DBA 在数据库服务器上以 sysadmin 身份执行
   执行前请：
     1. 备份 master 与 HuData 数据库；
     2. 确认没有其它应用/作业仍在使用 sa 登录（见 DB-Audit.sql 第 4 节"近期使用 sa 的会话"）；
     3. 把下面的 <强密码> 替换为新的随机强密码，并同步更新服务器上 Web.config 的连接字符串
        （connectionStrings/YLYConnectionstring 的 User ID / password）。
   脚本可重复执行。
   ===================================================================== */
SET NOCOUNT ON;
USE [master];
GO

/* ---------- ⑦ 每个应用独立的低权限账号 ---------- */
IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = N'hudata_app')
BEGIN
    CREATE LOGIN [hudata_app] WITH PASSWORD = N'<强密码>', CHECK_POLICY = ON, CHECK_EXPIRATION = OFF, DEFAULT_DATABASE = [HuData];
END
GO

USE [HuData];
GO
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'hudata_app')
    CREATE USER [hudata_app] FOR LOGIN [hudata_app];
GO
-- 网站只需要：读、写（含 SqlBulkCopy 批量插入）、执行存储过程。不需要 DDL、不需要 db_owner。
ALTER ROLE [db_datareader] ADD MEMBER [hudata_app];
ALTER ROLE [db_datawriter] ADD MEMBER [hudata_app];
GRANT EXECUTE ON SCHEMA::[dbo] TO [hudata_app];
-- 明确拒绝危险权限（即使以后被误加入其它角色）
DENY ALTER ANY SCHEMA TO [hudata_app];
DENY CREATE TABLE, CREATE PROCEDURE, CREATE FUNCTION, CREATE VIEW, CREATE ASSEMBLY TO [hudata_app];
DENY ALTER ANY USER, ALTER ANY ROLE TO [hudata_app];
GO

/* 原来的应用账号（本地开发库为 hudata；如生产使用其它账号请替换）不应是 sysadmin / db_owner */
USE [master];
GO
IF IS_SRVROLEMEMBER('sysadmin', 'hudata') = 1
    ALTER SERVER ROLE [sysadmin] DROP MEMBER [hudata];
GO
USE [HuData];
GO
IF EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'hudata')
   AND IS_ROLEMEMBER('db_owner', 'hudata') = 1
    ALTER ROLE [db_owner] DROP MEMBER [hudata];
GO

/* ---------- ⑦ 禁用 sa（先确认网站已改用 hudata_app 且运行正常） ---------- */
USE [master];
GO
-- 改名可防止按名称暴力破解；禁用后即使知道密码也无法登录
ALTER LOGIN [sa] WITH PASSWORD = N'<另一个随机强密码，不要保存>';
ALTER LOGIN [sa] DISABLE;
-- 可选：ALTER LOGIN [sa] WITH NAME = [sa_disabled];
GO

/* ---------- ⑧ 关闭危险功能 ---------- */
EXEC sp_configure 'show advanced options', 1;  RECONFIGURE;
EXEC sp_configure 'xp_cmdshell', 0;                RECONFIGURE;
EXEC sp_configure 'Ole Automation Procedures', 0;  RECONFIGURE;
EXEC sp_configure 'clr enabled', 0;                RECONFIGURE;
EXEC sp_configure 'clr strict security', 1;        RECONFIGURE;
EXEC sp_configure 'external scripts enabled', 0;   RECONFIGURE;  -- 需重启 Launchpad 服务后生效（未安装 ML Services 时该项不存在可忽略报错）
EXEC sp_configure 'Ad Hoc Distributed Queries', 0; RECONFIGURE;
EXEC sp_configure 'remote admin connections', 0;   RECONFIGURE;
EXEC sp_configure 'show advanced options', 0;  RECONFIGURE;
GO

/* 普通账号不应能执行扩展过程 */
REVOKE EXECUTE ON xp_cmdshell FROM PUBLIC;
GO

/* 校验结果（应全部为 0，clr strict security 为 1） */
SELECT name, value_in_use
FROM sys.configurations
WHERE name IN ('xp_cmdshell','Ole Automation Procedures','clr enabled','clr strict security',
               'external scripts enabled','Ad Hoc Distributed Queries','remote admin connections');
SELECT name, is_disabled FROM sys.server_principals WHERE sid = 0x01;  -- sa
GO
