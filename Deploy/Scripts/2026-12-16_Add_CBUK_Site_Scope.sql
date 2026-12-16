/* =====================================================================
   HuData —— CBUK 站点隔离（Specimen Stocks / Tissue Withdraw / Storage Maps）
   ---------------------------------------------------------------------
   本脚本配合同日的代码改动一起上线，单独跑任何一半都不完整。

   做三件事：
     1) HUBASE_FUNCTION 新增站点权限项
          SpecimenStocks  : CBUK view only / CBUK edit only
          TissueWithdraw  : CBSD/CBSG/CBNC/CBUK view only / edit only
          StorageMaps     : CBSD/CBSG/CBNC/CBUK view only / edit only
        （TissueWithdraw、StorageMaps 原来只有 view，没有任何站点变体。
          四个站点都补齐，以后要隔离别的站点在 Role Management 里勾一下即可，
          不用再改代码。本次只把 CBUK 的授给 CBUK 角色。）

     2) 调整 CBUK Tissue Bank / CBUK Bank View 的权限
        这两个角色是从 CBNC 角色复制来的，带着两类问题：
          a. 持有普通 view / edit —— 代码里只要有普通 view，"CBxx view only"
             就不生效（Getdatagrid.ashx.cs / SiteScope.GetViewRegion），
             所以要把三个页面的 view / edit 换成 CBUK view only / CBUK edit only；
          b. 带着 CBNC 的站点权限（SpecimenStocks / RoutineMaintain / NewModel /
             Validation / Revival 的 "CBNC xxx only"）—— CBUK 角色不该有，全部移除。
        ★ 注意：RoutineMaintain / NewModel / Validation / Revival 目前没有 CBUK
          变体（不在本次范围内），移除后 CBUK 角色在这四个页面上没有权限。
          如果需要，按第 7 节的说明另行处理。

     3) 修正 CBNC Tissue Bank / CBNC Bank View
        同样的 a 类问题：它们持有 SpecimenStocks|view（CBNC Tissue Bank 还有
        SpecimenStocks|edit），导致 "CBNC view/edit only" 一直没生效，
        实际能看到并编辑全部站点的库存。去掉普通 view / edit 后隔离才真正生效。
        ★ 这会收窄现有 CBNC 用户在 Specimen Stocks 页面看到的数据范围，上线前
          请与 CBNC 方确认。不想动的话，把第 5 节整段注释掉即可。

   不动的部分：
     - CBSD Tissue Bank / CBSG Tissue Bank / Global BD/SD Group 有同样的
       view 冲突，本次不改，第 6 节会把它们列出来供确认，第 8 节附了修正脚本。
     - 其余角色、其余页面一律不动。

   幂等：重复执行不会重复插入，也不会重复删除。
   事务：全部写入在一个事务里，任一步失败自动回滚。

   执行：
     sqlcmd -S <PROD_SERVER> -d HuData -E -i 2026-12-16_Add_CBUK_Site_Scope.sql
   ===================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

USE [HuData];      --  <<< Prod 库名如不同请修改
GO

-- =====================================================================
-- 参数区
-- =====================================================================
DECLARE @OperatorUserCode nvarchar(50) = N'';   --  <<< 执行人 SYS_USER.USER_CODE，可留空

DECLARE @RoleUkBank  nvarchar(20) = N'CBUK Tissue Bank';
DECLARE @RoleUkView  nvarchar(20) = N'CBUK Bank View';
DECLARE @RoleNcBank  nvarchar(20) = N'CBNC Tissue Bank';
DECLARE @RoleNcView  nvarchar(20) = N'CBNC Bank View';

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
-- 1. 前置校验
-- =====================================================================
DECLARE @Roles TABLE (Tag nvarchar(10), RoleName nvarchar(20), RoleNo nvarchar(20) NULL);
INSERT INTO @Roles (Tag, RoleName) VALUES
    (N'UK_BANK', @RoleUkBank), (N'UK_VIEW', @RoleUkView),
    (N'NC_BANK', @RoleNcBank), (N'NC_VIEW', @RoleNcView);

UPDATE t SET t.RoleNo = r.ROLE_NO FROM @Roles t JOIN SYS_ROLE r ON r.ROLE_NAME = t.RoleName;

IF EXISTS (SELECT 1 FROM @Roles WHERE RoleNo IS NULL)
BEGIN
    SELECT N'角色未找到' AS 问题, RoleName AS 角色名 FROM @Roles WHERE RoleNo IS NULL;
    RAISERROR(N'有角色在 SYS_ROLE 中不存在。请先执行 2026-12-16_Add_CBUK_Roles.sql，脚本中止。', 16, 1);
    RETURN;
END

IF EXISTS (SELECT 1 FROM SYS_ROLE r JOIN @Roles t ON t.RoleName = r.ROLE_NAME
           GROUP BY r.ROLE_NAME HAVING COUNT(*) > 1)
BEGIN
    SELECT N'角色重名' AS 问题, r.ROLE_NAME AS 角色名, COUNT(*) AS 条数
      FROM SYS_ROLE r JOIN @Roles t ON t.RoleName = r.ROLE_NAME
     GROUP BY r.ROLE_NAME HAVING COUNT(*) > 1;
    RAISERROR(N'角色名在 SYS_ROLE 中不唯一，脚本中止。', 16, 1);
    RETURN;
END

BEGIN TRY
BEGIN TRANSACTION;

-- =====================================================================
-- 2. HUBASE_FUNCTION：补齐站点权限项（Hubase_Function_Id 是 IDENTITY，不显式赋值）
-- =====================================================================
DECLARE @Fn TABLE (Function_Name varchar(100), Operate varchar(100));

-- Specimen Stocks：CBSD / CBSG / CBNC 已存在，只补 CBUK
INSERT INTO @Fn (Function_Name, Operate) VALUES
    ('SpecimenStocks', 'CBUK view only'),
    ('SpecimenStocks', 'CBUK edit only');

-- Tissue Withdraw / Storage Maps：原来一个站点变体都没有，四个站点一次补齐
INSERT INTO @Fn (Function_Name, Operate)
SELECT f.n, s.r + ' ' + o.o
  FROM (VALUES ('TissueWithdraw'), ('StorageMaps')) AS f(n)
 CROSS JOIN (VALUES ('CBSD'), ('CBSG'), ('CBNC'), ('CBUK')) AS s(r)
 CROSS JOIN (VALUES ('view only'), ('edit only')) AS o(o);

INSERT INTO HUBASE_FUNCTION (Function_Name, Operate)
SELECT n.Function_Name, n.Operate
  FROM @Fn n
 WHERE NOT EXISTS (SELECT 1 FROM HUBASE_FUNCTION f
                    WHERE f.Function_Name = n.Function_Name AND f.Operate = n.Operate);

PRINT N'HUBASE_FUNCTION 新增功能项：' + CONVERT(nvarchar(10), @@ROWCOUNT) + N' 条';

-- =====================================================================
-- 3. 权限调整计划
--    Act = 'ADD' 授予，'DEL' 收回
-- =====================================================================
DECLARE @Plan TABLE (
    RoleNo        nvarchar(20)  NOT NULL,
    RoleName      nvarchar(20)  NOT NULL,
    Act           char(3)       NOT NULL,
    Function_Name varchar(100)  NOT NULL,
    Operate       varchar(100)  NOT NULL
);

-- ---- 3.1 CBUK Tissue Bank：三个页面改用 CBUK 站点权限 ----
INSERT INTO @Plan (RoleNo, RoleName, Act, Function_Name, Operate)
SELECT t.RoleNo, t.RoleName, x.Act, x.Fn, x.Op
  FROM @Roles t
 CROSS JOIN (VALUES
        ('DEL', 'SpecimenStocks', 'view'),
        ('DEL', 'SpecimenStocks', 'edit'),
        ('DEL', 'StorageMaps',    'view'),
        ('DEL', 'TissueWithdraw', 'view'),
        ('ADD', 'SpecimenStocks', 'CBUK view only'),
        ('ADD', 'SpecimenStocks', 'CBUK edit only'),
        ('ADD', 'StorageMaps',    'CBUK view only'),
        ('ADD', 'TissueWithdraw', 'CBUK view only')
     ) AS x(Act, Fn, Op)
 WHERE t.Tag = N'UK_BANK';

-- ---- 3.2 CBUK Bank View：只读，不给 edit ----
INSERT INTO @Plan (RoleNo, RoleName, Act, Function_Name, Operate)
SELECT t.RoleNo, t.RoleName, x.Act, x.Fn, x.Op
  FROM @Roles t
 CROSS JOIN (VALUES
        ('DEL', 'SpecimenStocks', 'view'),
        ('DEL', 'SpecimenStocks', 'edit'),
        ('DEL', 'StorageMaps',    'view'),
        ('DEL', 'TissueWithdraw', 'view'),
        ('ADD', 'SpecimenStocks', 'CBUK view only'),
        ('ADD', 'StorageMaps',    'CBUK view only'),
        ('ADD', 'TissueWithdraw', 'CBUK view only')
     ) AS x(Act, Fn, Op)
 WHERE t.Tag = N'UK_VIEW';

-- ---- 3.3 CBUK 两个角色：清掉复制过来的 CBNC 站点权限 ----
INSERT INTO @Plan (RoleNo, RoleName, Act, Function_Name, Operate)
SELECT t.RoleNo, t.RoleName, 'DEL', f.Function_Name, f.Operate
  FROM @Roles t
  JOIN SYS_PERM p ON p.ROLE_NO = t.RoleNo
  JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
 WHERE t.Tag IN (N'UK_BANK', N'UK_VIEW')
   AND (f.Operate LIKE 'CBNC %only' OR f.Operate LIKE 'CBSD %only' OR f.Operate LIKE 'CBSG %only');

-- =====================================================================
-- 4. 执行权限调整
-- =====================================================================
DELETE p
  FROM SYS_PERM p
  JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
  JOIN @Plan x ON x.RoleNo = p.ROLE_NO AND x.Act = 'DEL'
              AND x.Function_Name = f.Function_Name AND x.Operate = f.Operate;

PRINT N'收回权限：' + CONVERT(nvarchar(10), @@ROWCOUNT) + N' 条';

INSERT INTO SYS_PERM (ROLE_NO, FUNCTION_ID, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
SELECT DISTINCT x.RoleNo, CONVERT(nvarchar(20), f.Hubase_Function_Id), @OperatorId, @Now, @OperatorId, @Now
  FROM @Plan x
  JOIN HUBASE_FUNCTION f ON f.Function_Name = x.Function_Name AND f.Operate = x.Operate
 WHERE x.Act = 'ADD'
   AND NOT EXISTS (SELECT 1 FROM SYS_PERM t
                    WHERE t.ROLE_NO = x.RoleNo
                      AND t.FUNCTION_ID = CONVERT(nvarchar(20), f.Hubase_Function_Id));

PRINT N'授予权限：' + CONVERT(nvarchar(10), @@ROWCOUNT) + N' 条';

-- =====================================================================
-- 5. 修正 CBNC Tissue Bank / CBNC Bank View
--    去掉 SpecimenStocks 的普通 view / edit，让已有的 "CBNC xxx only" 真正生效。
--    ★ 不想改动 CBNC 角色的话，把本节整段注释掉。
-- =====================================================================
DELETE p
  FROM SYS_PERM p
  JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
  JOIN @Roles t ON t.RoleNo = p.ROLE_NO
 WHERE t.Tag IN (N'NC_BANK', N'NC_VIEW')
   AND f.Function_Name = 'SpecimenStocks'
   AND f.Operate IN ('view', 'edit')
   -- 只有在确实持有对应的 CBNC 限制项时才去掉，避免把权限删空
   AND EXISTS (SELECT 1
                 FROM SYS_PERM p2
                 JOIN HUBASE_FUNCTION f2 ON CONVERT(nvarchar(20), f2.Hubase_Function_Id) = p2.FUNCTION_ID
                WHERE p2.ROLE_NO = p.ROLE_NO
                  AND f2.Function_Name = 'SpecimenStocks'
                  AND f2.Operate = 'CBNC ' + CASE f.Operate WHEN 'view' THEN 'view only' ELSE 'edit only' END);

PRINT N'CBNC 角色收回普通 view/edit：' + CONVERT(nvarchar(10), @@ROWCOUNT) + N' 条';

COMMIT TRANSACTION;
PRINT N'== 提交成功 ==';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'== 已回滚，未做任何更改 ==';
    THROW;
END CATCH

-- =====================================================================
-- 6. 结果核对（只读）
-- =====================================================================
PRINT N'';
PRINT N'== 结果一：四个角色在三个页面上的权限 ==';
SELECT t.RoleName AS 角色, f.Function_Name AS 功能, f.Operate AS 操作
  FROM @Roles t
  JOIN SYS_PERM p ON p.ROLE_NO = t.RoleNo
  JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
 WHERE f.Function_Name IN ('SpecimenStocks', 'TissueWithdraw', 'StorageMaps')
 ORDER BY t.Tag, f.Function_Name, f.Operate;

PRINT N'== 结果二：CBUK 角色的全部权限（确认没有残留的 CBNC 项）==';
SELECT t.RoleName AS 角色, f.Function_Name AS 功能, f.Operate AS 操作
  FROM @Roles t
  JOIN SYS_PERM p ON p.ROLE_NO = t.RoleNo
  JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
 WHERE t.Tag IN (N'UK_BANK', N'UK_VIEW')
 ORDER BY t.Tag, f.Function_Name, f.Operate;

PRINT N'== 结果三：仍然存在 view / CBxx view only 冲突的角色（本次未处理，供确认）==';
PRINT N'   这些角色同时持有普通 view(或 edit) 和站点限制项，站点限制对它们不生效。';
SELECT r.ROLE_NO AS 角色编号, r.ROLE_NAME AS 角色, f.Function_Name AS 功能,
       MAX(CASE WHEN f.Operate = 'view' THEN 'Y' END) AS 有普通view,
       MAX(CASE WHEN f.Operate = 'edit' THEN 'Y' END) AS 有普通edit,
       MAX(CASE WHEN f.Operate LIKE 'CB_ _ view only' OR f.Operate LIKE 'CB% view only' THEN f.Operate END) AS 站点view,
       MAX(CASE WHEN f.Operate LIKE 'CB% edit only' THEN f.Operate END) AS 站点edit
  FROM SYS_PERM p
  JOIN SYS_ROLE r ON r.ROLE_NO = p.ROLE_NO
  JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
 GROUP BY r.ROLE_NO, r.ROLE_NAME, f.Function_Name
HAVING (MAX(CASE WHEN f.Operate = 'view' THEN 1 END) = 1
        AND MAX(CASE WHEN f.Operate LIKE 'CB% view only' THEN 1 END) = 1)
    OR (MAX(CASE WHEN f.Operate = 'edit' THEN 1 END) = 1
        AND MAX(CASE WHEN f.Operate LIKE 'CB% edit only' THEN 1 END) = 1)
 ORDER BY r.ROLE_NAME, f.Function_Name;

PRINT N'== 结果四：PDX-UK 位置节点与 CBUK 库存数据 ==';
SELECT (SELECT COUNT(*) FROM Location WHERE AID LIKE 'CrownBio:PDX-UK%')      AS PDX_UK位置节点数,
       (SELECT COUNT(*) FROM Specimen_Stock WHERE Region = 'CBUK')            AS Region为CBUK的库存数,
       (SELECT COUNT(*) FROM Specimen_Stock
         WHERE Location_ID LIKE 'CrownBio:PDX-UK:%')                          AS 库位在PDX_UK下的库存数,
       (SELECT COUNT(*) FROM Tissue_Withdraw
         WHERE Location_ID LIKE 'CrownBio:PDX-UK:%')                          AS 库位在PDX_UK下的取样数;
GO

/* =====================================================================
   7. CBUK 角色在 Routine Maintain / New Model / Validation / Revival 上的权限
   ---------------------------------------------------------------------
   本脚本把 CBUK 角色从 CBNC 复制来的 "CBNC xxx only" 全部移除了，所以 CBUK
   角色现在在这四个页面上没有权限。这四个页面不在本次改造范围内，还没有 CBUK
   站点变体，代码里 Person.ashx.cs 的 CheckIsRole_Edit / CheckIsRole_View 以及
   RoutineMaintain 的 LOCATION 赋值也只认 CBSD / CBSG / CBNC。

   如果 CBUK 需要这四个页面，有两种做法：
     A. 先给不分站点的 view / edit（能看到全部站点的数据，隔离不住）：
          -- 把下面的功能项授给 CBUK 角色
          -- RoutineMaintain|view, NewModel|view, Validation|view, Revival|view ...
     B. 按本次同样的方式新增 CBUK 变体并改代码（Person.ashx.cs 约 4884 行
        row.LOCATION = cbsd ? ... : cbnc ? ... : _location; 需要一并处理）。
   两种都请另开需求，不要在本脚本里临时加。
   ===================================================================== */

/* =====================================================================
   8. 可选：按同样方式修正 CBSD / CBSG Tissue Bank 的 view 冲突
   （它们和 CBNC 角色问题一样，本次未处理；确认后再执行）
   ---------------------------------------------------------------------
USE [HuData];
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;
    DELETE p
      FROM SYS_PERM p
      JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
      JOIN SYS_ROLE r ON r.ROLE_NO = p.ROLE_NO
     WHERE r.ROLE_NAME IN (N'CBSD Tissue Bank', N'CBSG Tissue Bank')
       AND f.Function_Name = 'SpecimenStocks'
       AND f.Operate IN ('view', 'edit')
       AND EXISTS (SELECT 1
                     FROM SYS_PERM p2
                     JOIN HUBASE_FUNCTION f2 ON CONVERT(nvarchar(20), f2.Hubase_Function_Id) = p2.FUNCTION_ID
                    WHERE p2.ROLE_NO = p.ROLE_NO
                      AND f2.Function_Name = 'SpecimenStocks'
                      AND f2.Operate = CASE WHEN r.ROLE_NAME = N'CBSD Tissue Bank' THEN 'CBSD ' ELSE 'CBSG ' END
                                       + CASE f.Operate WHEN 'view' THEN 'view only' ELSE 'edit only' END);
COMMIT TRANSACTION;
GO
   ===================================================================== */

/* =====================================================================
   9. 回退脚本（撤销本次权限调整，恢复到执行前的状态）
   ---------------------------------------------------------------------
USE [HuData];
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;
    DECLARE @R TABLE (Tag nvarchar(10), RoleNo nvarchar(20));
    INSERT INTO @R SELECT N'UK', ROLE_NO FROM SYS_ROLE WHERE ROLE_NAME IN (N'CBUK Tissue Bank', N'CBUK Bank View');
    INSERT INTO @R SELECT N'NC', ROLE_NO FROM SYS_ROLE WHERE ROLE_NAME IN (N'CBNC Tissue Bank', N'CBNC Bank View');

    DECLARE @Op decimal(18,0), @T datetime = GETDATE();
    SELECT TOP 1 @Op = USER_ID FROM SYS_USER WHERE IS_ADMIN = 'Y' ORDER BY USER_ID;

    -- 9.1 CBUK 角色：删掉本次新授的 CBUK 权限
    DELETE p FROM SYS_PERM p
      JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = p.FUNCTION_ID
      JOIN @R x ON x.RoleNo = p.ROLE_NO AND x.Tag = N'UK'
     WHERE f.Operate LIKE 'CBUK %only';

    -- 9.2 CBUK 角色：恢复成与 CBNC 参照角色一致（即 2026-12-16_Add_CBUK_Roles.sql 跑完的状态）
    INSERT INTO SYS_PERM (ROLE_NO, FUNCTION_ID, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
    SELECT u.ROLE_NO, s.FUNCTION_ID, @Op, @T, @Op, @T
      FROM (SELECT ROLE_NO, CASE ROLE_NAME WHEN N'CBUK Tissue Bank' THEN N'CBNC Tissue Bank'
                                           ELSE N'CBNC Bank View' END AS SrcName
              FROM SYS_ROLE WHERE ROLE_NAME IN (N'CBUK Tissue Bank', N'CBUK Bank View')) u
      JOIN SYS_ROLE src ON src.ROLE_NAME = u.SrcName
      JOIN SYS_PERM s   ON s.ROLE_NO = src.ROLE_NO
     WHERE NOT EXISTS (SELECT 1 FROM SYS_PERM t WHERE t.ROLE_NO = u.ROLE_NO AND t.FUNCTION_ID = s.FUNCTION_ID);

    -- 9.3 CBNC 角色：把第 5 节删掉的普通 view / edit 加回来
    INSERT INTO SYS_PERM (ROLE_NO, FUNCTION_ID, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
    SELECT x.RoleNo, CONVERT(nvarchar(20), f.Hubase_Function_Id), @Op, @T, @Op, @T
      FROM @R x
      JOIN SYS_ROLE r ON r.ROLE_NO = x.RoleNo
      JOIN HUBASE_FUNCTION f ON f.Function_Name = 'SpecimenStocks'
                            AND f.Operate IN ('view', 'edit')
     WHERE x.Tag = N'NC'
       AND (f.Operate = 'view' OR r.ROLE_NAME = N'CBNC Tissue Bank')
       AND NOT EXISTS (SELECT 1 FROM SYS_PERM t WHERE t.ROLE_NO = x.RoleNo
                        AND t.FUNCTION_ID = CONVERT(nvarchar(20), f.Hubase_Function_Id));
COMMIT TRANSACTION;
GO
-- 9.4 可选：删掉本次新增的 HUBASE_FUNCTION 功能项（确认没有任何角色还在用）
-- DELETE f FROM HUBASE_FUNCTION f
--  WHERE (f.Function_Name = 'SpecimenStocks' AND f.Operate LIKE 'CBUK %only')
--     OR (f.Function_Name IN ('TissueWithdraw','StorageMaps') AND f.Operate LIKE 'CB% only')
--    AND NOT EXISTS (SELECT 1 FROM SYS_PERM p WHERE p.FUNCTION_ID = CONVERT(nvarchar(20), f.Hubase_Function_Id));
   ===================================================================== */
