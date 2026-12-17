/* =====================================================================
   Tissue Withdraw 与 Stock Locations 的编辑权限
   2026-12-17

   起因：这两个页面有真正的写操作，却从来没有 edit 功能项 ——
     Tissue Withdraw   Confirm / Cancel
     Stock Locations   新增 / 改名 / 删除 / 复制库位节点
   页面没有 edit 门，服务端也查不到 edit 权限，于是「能不能改」只能从
   「能不能看」推出来：只读角色 CBxx Bank View 一样能 Confirm，
   任何能打开 Stock Locations 的人都能删库位树。

   本脚本把权限模型补成和 Specimen Stocks 一致的两条轴：
     view / edit            能不能做
     CBxx view/edit only    对哪个站点的数据做

   三件事：
     1. 删掉 StorageMaps 的 CBxx edit only —— 那是只读页面，没有任何
        写操作，4 条功能项没有任何代码读它（GetEditRegion 全代码只用
        SpecimenStocks 和 TissueWithdraw 两个实参调用）
     2. 新增 TissueWithdraw|edit，授给现在就该保留 Confirm/Cancel 的角色
     3. 新增 Locations|edit 和 Locations|CBxx edit only，按站点授权

   **必须和代码一起发布**：脚本先跑、代码没发，新功能项没人读，行为不变；
   代码先发、脚本没跑，所有人都会失去 Confirm 和库位编辑。

   授权原则是「谁现在能做，之后还能做」，只有两类例外（这正是要修的）：
     CBNC Bank View / CBUK Bank View  失去 Confirm 和库位编辑
     CBxx Tissue Bank                 库位编辑收窄到本站点

   幂等：重复执行不会再改动任何数据。
   前置：先跑 2026-12-16 的三个脚本。
   ===================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;

-- =====================================================================
-- 参数区
-- =====================================================================
DECLARE @OperatorUserCode nvarchar(50) = N'';   --  <<< 执行人 SYS_USER.USER_CODE，可留空

/* 要授予普通 edit 的角色。不该保留编辑权的，从这里删掉即可。 */
DECLARE @GrantPlain TABLE (FunctionName nvarchar(50), RoleName nvarchar(20));
INSERT INTO @GrantPlain (FunctionName, RoleName) VALUES
    (N'TissueWithdraw', N'Admin'),
    (N'TissueWithdraw', N'Tissue Bank QC'),
    (N'TissueWithdraw', N'Liquid PDX bank'),
    (N'TissueWithdraw', N'IDBS.temp'),              -- 临时账号，确认是否还在用
    (N'Locations',      N'Admin'),
    (N'Locations',      N'Tissue Bank QC'),
    (N'Locations',      N'IDBS.temp'),              -- 同上
    (N'Locations',      N'PDX Project Register');   -- 只做登记，可考虑去掉

/* 要授予 CBxx edit only 的角色（库位编辑限定到本站点） */
DECLARE @GrantScoped TABLE (FunctionName nvarchar(50), RoleName nvarchar(20), Region varchar(10));
INSERT INTO @GrantScoped (FunctionName, RoleName, Region) VALUES
    (N'Locations', N'CBNC Tissue Bank', 'CBNC'),
    (N'Locations', N'CBSD Tissue Bank', 'CBSD'),
    (N'Locations', N'CBSG Tissue Bank', 'CBSG'),
    (N'Locations', N'CBUK Tissue Bank', 'CBUK');

DECLARE @OperatorId decimal(18, 0) = NULL;
DECLARE @Now datetime = GETDATE();

IF LEN(LTRIM(RTRIM(@OperatorUserCode))) > 0
    SELECT TOP 1 @OperatorId = USER_ID FROM SYS_USER WHERE USER_CODE = @OperatorUserCode;
IF @OperatorId IS NULL
    SELECT TOP 1 @OperatorId = USER_ID FROM SYS_USER WHERE IS_ADMIN = 'Y' ORDER BY USER_ID;
IF @OperatorId IS NULL
BEGIN
    RAISERROR(N'未能确定执行人 USER_ID：请在参数区填写 @OperatorUserCode。', 16, 1);
    RETURN;
END

-- =====================================================================
-- 1. 前置校验：角色都得存在
-- =====================================================================
DECLARE @Missing nvarchar(max) = NULL;

SELECT @Missing = COALESCE(@Missing + N', ', N'') + x.RoleName
FROM (
    SELECT DISTINCT RoleName FROM @GrantPlain
    UNION SELECT DISTINCT RoleName FROM @GrantScoped
) x
WHERE NOT EXISTS (SELECT 1 FROM SYS_ROLE r WHERE r.ROLE_NAME = x.RoleName);

IF @Missing IS NOT NULL
BEGIN
    RAISERROR(N'中止：以下角色不存在 —— %s。请在参数区修正角色名。', 16, 1, @Missing);
    RETURN;
END

-- =====================================================================
-- 2. 改动前：谁能做这两件事
-- =====================================================================
PRINT N'=== 改动前：能 Confirm/Cancel 或改库位的角色 ===';
SELECT r.ROLE_NAME AS 角色, f.Function_Name AS 功能, f.Operate AS 权限,
       (SELECT COUNT(*) FROM SYS_USER_ROLE ur WHERE ur.ROLE_NO = r.ROLE_NO) AS 用户数
FROM SYS_ROLE r
JOIN SYS_PERM p ON p.ROLE_NO = r.ROLE_NO
JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
WHERE f.Function_Name IN (N'TissueWithdraw', N'Locations')
ORDER BY f.Function_Name, r.ROLE_NAME, f.Operate;

BEGIN TRANSACTION;

-- =====================================================================
-- 3. 删掉 StorageMaps 的 CBxx edit only（只读页面，死数据）
-- =====================================================================
DELETE p
FROM SYS_PERM p
JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
WHERE f.Function_Name = N'StorageMaps' AND f.Operate LIKE 'CB% edit only';
DECLARE @DelPerm int = @@ROWCOUNT;

DECLARE @DroppedFunc TABLE (Hubase_Function_Id decimal(18, 0));
DELETE FROM HUBASE_FUNCTION
OUTPUT deleted.Hubase_Function_Id INTO @DroppedFunc
WHERE Function_Name = N'StorageMaps' AND Operate LIKE 'CB% edit only';
DECLARE @DelFunc int = @@ROWCOUNT;

PRINT N'';
PRINT N'StorageMaps 删除 CBxx edit only：功能项 ' + CONVERT(nvarchar(10), @DelFunc)
      + N' 条，权限 ' + CONVERT(nvarchar(10), @DelPerm) + N' 条';

-- =====================================================================
-- 4. 新增功能项
-- =====================================================================
INSERT INTO HUBASE_FUNCTION (Function_Name, Operate)
SELECT x.Function_Name, x.Operate
FROM (
    SELECT N'TissueWithdraw' AS Function_Name, 'edit' AS Operate
    UNION ALL SELECT N'Locations', 'edit'
    UNION ALL SELECT N'Locations', 'CBSD edit only'
    UNION ALL SELECT N'Locations', 'CBSG edit only'
    UNION ALL SELECT N'Locations', 'CBNC edit only'
    UNION ALL SELECT N'Locations', 'CBUK edit only'
) x
WHERE NOT EXISTS (SELECT 1 FROM HUBASE_FUNCTION f
                  WHERE f.Function_Name = x.Function_Name AND f.Operate = x.Operate);
PRINT N'新增功能项：' + CONVERT(nvarchar(10), @@ROWCOUNT) + N' 条';

-- =====================================================================
-- 5. 授权
-- =====================================================================
INSERT INTO SYS_PERM (ROLE_NO, FUNCTION_ID, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
SELECT r.ROLE_NO, CONVERT(nvarchar(20), f.Hubase_Function_Id), @OperatorId, @Now, @OperatorId, @Now
FROM @GrantPlain g
JOIN SYS_ROLE r ON r.ROLE_NAME = g.RoleName
JOIN HUBASE_FUNCTION f ON f.Function_Name = g.FunctionName AND f.Operate = 'edit'
WHERE NOT EXISTS (SELECT 1 FROM SYS_PERM p
                  WHERE p.ROLE_NO = r.ROLE_NO
                    AND p.FUNCTION_ID = CONVERT(nvarchar(20), f.Hubase_Function_Id));
DECLARE @GrantedPlain int = @@ROWCOUNT;

INSERT INTO SYS_PERM (ROLE_NO, FUNCTION_ID, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
SELECT r.ROLE_NO, CONVERT(nvarchar(20), f.Hubase_Function_Id), @OperatorId, @Now, @OperatorId, @Now
FROM @GrantScoped g
JOIN SYS_ROLE r ON r.ROLE_NAME = g.RoleName
JOIN HUBASE_FUNCTION f ON f.Function_Name = g.FunctionName AND f.Operate = g.Region + ' edit only'
WHERE NOT EXISTS (SELECT 1 FROM SYS_PERM p
                  WHERE p.ROLE_NO = r.ROLE_NO
                    AND p.FUNCTION_ID = CONVERT(nvarchar(20), f.Hubase_Function_Id));
DECLARE @GrantedScoped int = @@ROWCOUNT;

PRINT N'授予普通 edit：' + CONVERT(nvarchar(10), @GrantedPlain)
      + N' 条；授予 CBxx edit only：' + CONVERT(nvarchar(10), @GrantedScoped) + N' 条';

-- =====================================================================
-- 6. 提交前校验
-- =====================================================================
/* 6.1 StorageMaps 不该再有任何 edit 类功能项 */
DECLARE @SmLeft int = (SELECT COUNT(*) FROM HUBASE_FUNCTION
                       WHERE Function_Name = N'StorageMaps' AND Operate LIKE '%edit%');

/* 6.2 本次删掉的功能项，不能还留着指向它的权限行。
       只查本次删的这几条，不做全库孤儿检查 —— 库里本来就有历史遗留的
       孤儿权限（功能项早被删、权限行没清），全库检查会把它们一起算进来。 */
DECLARE @Orphan int = (
    SELECT COUNT(*) FROM SYS_PERM p
    JOIN @DroppedFunc d ON CONVERT(nvarchar(20), d.Hubase_Function_Id) = p.FUNCTION_ID);

/* 6.3 参数区点名要授权的角色，必须真的拿到了 */
DECLARE @NotGranted int = (
    SELECT COUNT(*) FROM (
        SELECT g.RoleName, g.FunctionName, 'edit' AS Op FROM @GrantPlain g
        UNION ALL
        SELECT g.RoleName, g.FunctionName, g.Region + ' edit only' FROM @GrantScoped g
    ) x
    JOIN SYS_ROLE r ON r.ROLE_NAME = x.RoleName
    WHERE NOT EXISTS (
        SELECT 1 FROM SYS_PERM p
        JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
        WHERE p.ROLE_NO = r.ROLE_NO AND f.Function_Name = x.FunctionName AND f.Operate = x.Op));

IF @SmLeft > 0 OR @Orphan > 0 OR @NotGranted > 0
BEGIN
    ROLLBACK TRANSACTION;
    RAISERROR(N'已回滚：StorageMaps 残留 edit 功能项 %d 条，孤儿权限 %d 条，未授权成功 %d 条。',
              16, 1, @SmLeft, @Orphan, @NotGranted);
    RETURN;
END

COMMIT TRANSACTION;
PRINT N'== 提交成功 ==';

-- =====================================================================
-- 7. 结果
-- =====================================================================
PRINT N'';
PRINT N'=== 改动后：Tissue Withdraw / Stock Locations 的权限 ===';
SELECT r.ROLE_NAME AS 角色, f.Function_Name AS 功能,
       MAX(CASE WHEN f.Operate = 'view' THEN 'view' END) AS 普通view,
       MAX(CASE WHEN f.Operate LIKE 'CB% view only' THEN f.Operate END) AS 站点view,
       MAX(CASE WHEN f.Operate = 'edit' THEN 'edit' END) AS 普通edit,
       MAX(CASE WHEN f.Operate LIKE 'CB% edit only' THEN f.Operate END) AS 站点edit,
       (SELECT COUNT(*) FROM SYS_USER_ROLE ur WHERE ur.ROLE_NO = r.ROLE_NO) AS 用户数
FROM SYS_ROLE r
JOIN SYS_PERM p ON p.ROLE_NO = r.ROLE_NO
JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
WHERE f.Function_Name IN (N'TissueWithdraw', N'Locations')
GROUP BY r.ROLE_NO, r.ROLE_NAME, f.Function_Name
ORDER BY f.Function_Name, r.ROLE_NAME;

PRINT N'';
PRINT N'=== 能打开页面但不能再编辑的角色（本次有意收回）===';
SELECT r.ROLE_NAME AS 角色, f.Function_Name AS 功能,
       (SELECT COUNT(*) FROM SYS_USER_ROLE ur WHERE ur.ROLE_NO = r.ROLE_NO) AS 用户数
FROM SYS_ROLE r
JOIN SYS_PERM p ON p.ROLE_NO = r.ROLE_NO
JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
WHERE f.Function_Name IN (N'TissueWithdraw', N'Locations')
  AND f.Operate LIKE '%view%'
GROUP BY r.ROLE_NO, r.ROLE_NAME, f.Function_Name
HAVING NOT EXISTS (
    SELECT 1 FROM SYS_PERM p2
    JOIN HUBASE_FUNCTION f2 ON CONVERT(nvarchar(20), f2.Hubase_Function_Id) = p2.FUNCTION_ID
    WHERE p2.ROLE_NO = r.ROLE_NO AND f2.Function_Name = f.Function_Name AND f2.Operate LIKE '%edit%')
ORDER BY f.Function_Name, r.ROLE_NAME;

/* =====================================================================
   8. 回退

   收回本次授予的 edit，删掉新增的功能项，并把 StorageMaps 的
   CBxx edit only 建回来（它只是死数据，回退时补上是为了和上一版一致）。

BEGIN TRANSACTION;

DELETE p
FROM SYS_PERM p
JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
WHERE (f.Function_Name = N'TissueWithdraw' AND f.Operate = 'edit')
   OR (f.Function_Name = N'Locations' AND f.Operate LIKE '%edit%');

DELETE FROM HUBASE_FUNCTION
WHERE (Function_Name = N'TissueWithdraw' AND Operate = 'edit')
   OR (Function_Name = N'Locations' AND Operate LIKE '%edit%');

INSERT INTO HUBASE_FUNCTION (Function_Name, Operate)
SELECT N'StorageMaps', o.Operate
FROM (SELECT 'CBSD edit only' AS Operate UNION ALL SELECT 'CBSG edit only'
      UNION ALL SELECT 'CBNC edit only' UNION ALL SELECT 'CBUK edit only') o
WHERE NOT EXISTS (SELECT 1 FROM HUBASE_FUNCTION f
                  WHERE f.Function_Name = N'StorageMaps' AND f.Operate = o.Operate);

INSERT INTO SYS_PERM (ROLE_NO, FUNCTION_ID, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
SELECT r.ROLE_NO, CONVERT(nvarchar(20), f.Hubase_Function_Id), 2, GETDATE(), 2, GETDATE()
FROM SYS_ROLE r
JOIN HUBASE_FUNCTION f ON f.Function_Name = N'StorageMaps'
                      AND f.Operate = LEFT(r.ROLE_NAME, 4) + ' edit only'
WHERE r.ROLE_NAME IN (N'CBNC Tissue Bank', N'CBSD Tissue Bank',
                      N'CBSG Tissue Bank', N'CBUK Tissue Bank')
  AND NOT EXISTS (SELECT 1 FROM SYS_PERM p
                  WHERE p.ROLE_NO = r.ROLE_NO
                    AND p.FUNCTION_ID = CONVERT(nvarchar(20), f.Hubase_Function_Id));

COMMIT TRANSACTION;
   ===================================================================== */
