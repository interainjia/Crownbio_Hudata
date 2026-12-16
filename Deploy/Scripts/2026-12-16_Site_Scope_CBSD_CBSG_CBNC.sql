/* =====================================================================
   CBSD / CBSG / CBNC 站点隔离做实
   2026-12-16

   目标状态（Specimen Stocks / Tissue Withdraw / Storage Maps 三个页面）：
     CBxx Bank View    只有  CBxx view only
     CBxx Tissue Bank  只有  CBxx view only + CBxx edit only

   做法：把这些角色上的普通 view / edit 删掉。

   为什么必须删：Role Management 页面上勾了「CBxx view only」并不会自动
   取消「view」。两个都在时，ojbReportRule.GetUserFunctions 先命中普通
   view，代码按「不受限」处理，站点限制等于没加。
   Tissue Withdraw / Storage Maps 没有普通 edit 功能项，所以 CBxx edit
   only 在编辑侧本来就生效 —— 于是会出现「列表里看得到全部站点、点
   Confirm 却被拒」的割裂状态。删掉普通 view 才能两边一致。

   只在角色确实持有对应的 CBxx view only / CBxx edit only 时才删，
   不会把某个角色删成没有任何权限。

   幂等：重复执行不会再改动任何数据。
   前置：先跑 2026-12-16_Add_CBUK_Site_Scope.sql（它补齐了功能项）。

   注意：本脚本不碰 Global BD/SD Group。该角色在 Specimen Stocks 上同时
   持有 view 和 CBSD view only，按上面的规则它是「不受限」—— 对一个
   Global 角色来说这多半就是想要的效果，所以留着不动，只在第 5 节列出来。
   ===================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @Roles TABLE (ROLE_NAME nvarchar(20) PRIMARY KEY, REGION varchar(10));
INSERT INTO @Roles (ROLE_NAME, REGION) VALUES
    (N'CBNC Bank View',   'CBNC'),
    (N'CBNC Tissue Bank', 'CBNC'),
    (N'CBSD Tissue Bank', 'CBSD'),
    (N'CBSG Tissue Bank', 'CBSG'),
    (N'CBUK Bank View',   'CBUK'),   -- 建角色脚本已处理，这里是空跑
    (N'CBUK Tissue Bank', 'CBUK');   -- 同上

DECLARE @Funcs TABLE (Function_Name nvarchar(50) PRIMARY KEY);
INSERT INTO @Funcs (Function_Name) VALUES
    (N'SpecimenStocks'), (N'TissueWithdraw'), (N'StorageMaps');

/* ---------------------------------------------------------------------
   1. 前置校验
   ------------------------------------------------------------------ */
DECLARE @Missing nvarchar(max);

/* 不用 FOR XML ... .value()：那需要 QUOTED_IDENTIFIER ON，
   而 sqlcmd 默认是 OFF，脚本会在这里直接报错。 */
SET @Missing = NULL;
SELECT @Missing = COALESCE(@Missing + N', ', N'') + tr.ROLE_NAME
FROM @Roles tr
WHERE NOT EXISTS (SELECT 1 FROM SYS_ROLE r WHERE r.ROLE_NAME = tr.ROLE_NAME);

IF @Missing IS NOT NULL
BEGIN
    RAISERROR(N'中止：以下角色不存在 —— %s。先确认角色名，或把它们从本脚本开头的 @Roles 列表里去掉。', 16, 1, @Missing);
    RETURN;
END

SET @Missing = NULL;
SELECT @Missing = COALESCE(@Missing + N', ', N'') + x.Need
FROM (
    SELECT DISTINCT fn.Function_Name + N'|' + tr.REGION + N' view only' AS Need
    FROM @Funcs fn
    CROSS JOIN @Roles tr
    WHERE NOT EXISTS (SELECT 1 FROM HUBASE_FUNCTION f
                      WHERE f.Function_Name = fn.Function_Name
                        AND f.Operate = tr.REGION + ' view only')
) x;

IF @Missing IS NOT NULL
BEGIN
    RAISERROR(N'中止：HUBASE_FUNCTION 缺少站点功能项 —— %s。先跑 2026-12-16_Add_CBUK_Site_Scope.sql。', 16, 1, @Missing);
    RETURN;
END

/* ---------------------------------------------------------------------
   2. 改动前的状态
   ------------------------------------------------------------------ */
PRINT N'=== 改动前 ===';
SELECT r.ROLE_NAME AS 角色, f.Function_Name AS 功能, f.Operate AS 权限
FROM SYS_ROLE r
JOIN SYS_PERM p ON p.ROLE_NO = r.ROLE_NO
JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
JOIN @Roles tr ON tr.ROLE_NAME = r.ROLE_NAME
JOIN @Funcs fn ON fn.Function_Name = f.Function_Name
ORDER BY r.ROLE_NAME, f.Function_Name, f.Operate;

/* ---------------------------------------------------------------------
   3. 删除普通 view / edit
   ------------------------------------------------------------------ */
DECLARE @Deleted TABLE (ROLE_NO nvarchar(20), FUNCTION_ID nvarchar(20),
                        CREATE_BY decimal(18,0), CREATE_TIME datetime,
                        UPDATE_BY decimal(18,0), UPDATE_TIME datetime);

BEGIN TRANSACTION;

DELETE p
OUTPUT deleted.ROLE_NO, deleted.FUNCTION_ID,
       deleted.CREATE_BY, deleted.CREATE_TIME,
       deleted.UPDATE_BY, deleted.UPDATE_TIME
INTO @Deleted
FROM SYS_PERM p
JOIN SYS_ROLE r ON r.ROLE_NO = p.ROLE_NO
JOIN @Roles tr ON tr.ROLE_NAME = r.ROLE_NAME
JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
JOIN @Funcs fn ON fn.Function_Name = f.Function_Name
WHERE f.Operate IN ('view', 'edit')
  /* 只有在角色确实持有对应的站点权限时才删，避免删成无权限 */
  AND EXISTS (
        SELECT 1
        FROM SYS_PERM p2
        JOIN HUBASE_FUNCTION f2 ON CONVERT(nvarchar(20), f2.Hubase_Function_Id) = p2.FUNCTION_ID
        WHERE p2.ROLE_NO = p.ROLE_NO
          AND f2.Function_Name = f.Function_Name
          AND f2.Operate = tr.REGION + ' ' + f.Operate + ' only');

DECLARE @DelCount int = (SELECT COUNT(*) FROM @Deleted);
PRINT N'';
PRINT N'收回普通 view / edit：' + CONVERT(nvarchar(10), @DelCount) + N' 条';

/* ---------------------------------------------------------------------
   4. 提交前校验：这几个角色在三个页面上不应再有普通 view / edit
   ------------------------------------------------------------------ */
DECLARE @Leftover int = (
    SELECT COUNT(*)
    FROM SYS_PERM p
    JOIN SYS_ROLE r ON r.ROLE_NO = p.ROLE_NO
    JOIN @Roles tr ON tr.ROLE_NAME = r.ROLE_NAME
    JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
    JOIN @Funcs fn ON fn.Function_Name = f.Function_Name
    WHERE f.Operate IN ('view', 'edit'));

/* 每个角色在每个页面上至少还得剩一条站点权限，否则就是删过头了 */
DECLARE @Emptied int = (
    SELECT COUNT(*)
    FROM @Deleted d
    JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = d.FUNCTION_ID
    WHERE NOT EXISTS (
        SELECT 1 FROM SYS_PERM p2
        JOIN HUBASE_FUNCTION f2 ON CONVERT(nvarchar(20), f2.Hubase_Function_Id) = p2.FUNCTION_ID
        WHERE p2.ROLE_NO = d.ROLE_NO AND f2.Function_Name = f.Function_Name));

IF @Leftover > 0 OR @Emptied > 0
BEGIN
    ROLLBACK TRANSACTION;
    RAISERROR(N'已回滚：残留普通 view/edit %d 条，被删空的页面 %d 个。', 16, 1, @Leftover, @Emptied);
    RETURN;
END

COMMIT TRANSACTION;
PRINT N'== 提交成功 ==';

/* ---------------------------------------------------------------------
   5. 结果
   ------------------------------------------------------------------ */
PRINT N'';
PRINT N'=== 改动后：六个站点角色在三个页面上的权限 ===';
SELECT r.ROLE_NAME AS 角色, f.Function_Name AS 功能,
       MAX(CASE WHEN f.Operate LIKE 'CB% view only' THEN f.Operate END) AS 站点view,
       MAX(CASE WHEN f.Operate LIKE 'CB% edit only' THEN f.Operate END) AS 站点edit,
       MAX(CASE WHEN f.Operate = 'view' THEN 'view' END) AS 普通view,
       MAX(CASE WHEN f.Operate = 'edit' THEN 'edit' END) AS 普通edit
FROM SYS_ROLE r
JOIN SYS_PERM p ON p.ROLE_NO = r.ROLE_NO
JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
JOIN @Roles tr ON tr.ROLE_NAME = r.ROLE_NAME
JOIN @Funcs fn ON fn.Function_Name = f.Function_Name
GROUP BY r.ROLE_NAME, f.Function_Name
ORDER BY r.ROLE_NAME, f.Function_Name;

PRINT N'';
PRINT N'=== 全库仍存在 view 冲突的角色（站点限制在这些角色上不生效）===';
PRINT N'(本脚本范围外；Global BD/SD Group 属于有意保留)';
SELECT r.ROLE_NAME AS 角色, f.Function_Name AS 功能,
       MAX(CASE WHEN f.Operate LIKE 'CB% view only' THEN f.Operate END) AS 站点view
FROM SYS_ROLE r
JOIN SYS_PERM p ON p.ROLE_NO = r.ROLE_NO
JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
WHERE f.Function_Name IN (N'SpecimenStocks', N'TissueWithdraw', N'StorageMaps')
GROUP BY r.ROLE_NAME, f.Function_Name
HAVING MAX(CASE WHEN f.Operate = 'view' THEN 1 END) = 1
   AND MAX(CASE WHEN f.Operate LIKE 'CB% view only' THEN 1 END) = 1
ORDER BY r.ROLE_NAME, f.Function_Name;

/* =====================================================================
   6. 回退

   把被删掉的普通 view / edit 加回去。按角色名和功能名匹配，不依赖 ID。

BEGIN TRANSACTION;

INSERT INTO SYS_PERM (ROLE_NO, FUNCTION_ID, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
SELECT r.ROLE_NO, CONVERT(nvarchar(20), f.Hubase_Function_Id), 2, GETDATE(), 2, GETDATE()
FROM SYS_ROLE r
CROSS JOIN HUBASE_FUNCTION f
WHERE r.ROLE_NAME IN (N'CBNC Bank View', N'CBNC Tissue Bank',
                      N'CBSD Tissue Bank', N'CBSG Tissue Bank')
  AND f.Function_Name IN (N'SpecimenStocks', N'TissueWithdraw', N'StorageMaps')
  AND f.Operate = 'view'
  AND NOT EXISTS (SELECT 1 FROM SYS_PERM p
                  WHERE p.ROLE_NO = r.ROLE_NO
                    AND p.FUNCTION_ID = CONVERT(nvarchar(20), f.Hubase_Function_Id));

INSERT INTO SYS_PERM (ROLE_NO, FUNCTION_ID, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
SELECT r.ROLE_NO, CONVERT(nvarchar(20), f.Hubase_Function_Id), 2, GETDATE(), 2, GETDATE()
FROM SYS_ROLE r
CROSS JOIN HUBASE_FUNCTION f
WHERE r.ROLE_NAME IN (N'CBSD Tissue Bank', N'CBSG Tissue Bank')
  AND f.Function_Name = N'SpecimenStocks'
  AND f.Operate = 'edit'
  AND NOT EXISTS (SELECT 1 FROM SYS_PERM p
                  WHERE p.ROLE_NO = r.ROLE_NO
                    AND p.FUNCTION_ID = CONVERT(nvarchar(20), f.Hubase_Function_Id));

COMMIT TRANSACTION;
   ===================================================================== */
