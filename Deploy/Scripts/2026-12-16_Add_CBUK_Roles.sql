/* =====================================================================
   HuData —— 新增两个角色（Role Management / SYS_ROLE）
   ---------------------------------------------------------------------
   目标：
     1) CBUK Tissue Bank  —— 权限完整复制自 CBNC Tissue Bank
     2) CBUK Bank View    —— 权限完整复制自 CBNC Bank View

   说明：
     * 本脚本完全复刻页面 RoleFunction.aspx.cs 的保存逻辑：
         - ROLE_NO 由 SYS_NO (NO_TYPE='R', YYMM='R') 顺序号生成，格式 'R' + 5 位补零
           （对应 SeqNoRule.getSeqNo("R", 5)）
         - IS_ENABLED='Y'、IS_ADMIN='N'
         - 权限写入 SYS_PERM(ROLE_NO, FUNCTION_ID)
     * ROLE_ID / PERM_ID 均为 IDENTITY 列，脚本不显式赋值。
     * 源角色按 ROLE_NAME 查找，不写死 ROLE_NO —— Prod 与测试库的
       ROLE_NO 可能不同。
     * 幂等：重复执行不会产生重复角色或重复权限行。
     * 整体包在事务中，任一步失败自动回滚。

   执行方式（任选其一）：
     sqlcmd -S <PROD_SERVER> -d HuData -E -f 65001 -i 2026-12-16_Add_CBUK_Roles.sql
     或在 SSMS 中打开、确认【参数区】后以“文本模式结果”执行。

   执行前请确认：
     - 第 50 行的数据库名与 Prod 实际库名一致；
     - 第 56 行 @OperatorUserCode 填写执行人的 SYS_USER.USER_CODE（留空则
       自动取第一个 IS_ADMIN='Y' 的账号，用于审计列 CREATE_BY / UPDATE_BY）。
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

DECLARE @NewRole1 nvarchar(20) = N'CBUK Tissue Bank';
DECLARE @SrcRole1 nvarchar(20) = N'CBNC Tissue Bank';
DECLARE @NewRole2 nvarchar(20) = N'CBUK Bank View';
DECLARE @SrcRole2 nvarchar(20) = N'CBNC Bank View';

-- =====================================================================
-- 0. 解析执行人（仅用于 CREATE_BY / UPDATE_BY 审计列）
-- =====================================================================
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

PRINT N'执行人 USER_ID = ' + CONVERT(nvarchar(20), @OperatorId);

-- =====================================================================
-- 1. 计划表
-- =====================================================================
DECLARE @Plan TABLE (
    Seq         int           NOT NULL,
    NewRoleName nvarchar(20)  NOT NULL,
    SrcRoleName nvarchar(20)  NOT NULL,
    SrcRoleNo   nvarchar(20)  NULL,
    NewRoleNo   nvarchar(20)  NULL,
    Action      nvarchar(30)  NULL
);

INSERT INTO @Plan (Seq, NewRoleName, SrcRoleName)
VALUES (1, @NewRole1, @SrcRole1),
       (2, @NewRole2, @SrcRole2);

-- =====================================================================
-- 2. 前置校验（任一不通过则不做任何写入）
-- =====================================================================

-- 2.1 源角色必须存在且唯一
UPDATE p
   SET p.SrcRoleNo = r.ROLE_NO
  FROM @Plan p
  JOIN SYS_ROLE r ON r.ROLE_NAME = p.SrcRoleName;

IF EXISTS (SELECT 1 FROM @Plan WHERE SrcRoleNo IS NULL)
BEGIN
    SELECT N'源角色未找到' AS 问题, SrcRoleName AS 角色名 FROM @Plan WHERE SrcRoleNo IS NULL;
    RAISERROR(N'参照的源角色在 SYS_ROLE 中不存在，脚本中止。', 16, 1);
    RETURN;
END

IF EXISTS (SELECT 1 FROM SYS_ROLE r JOIN @Plan p ON p.SrcRoleName = r.ROLE_NAME
           GROUP BY r.ROLE_NAME HAVING COUNT(*) > 1)
BEGIN
    SELECT N'源角色重名' AS 问题, r.ROLE_NAME AS 角色名, COUNT(*) AS 条数
      FROM SYS_ROLE r JOIN @Plan p ON p.SrcRoleName = r.ROLE_NAME
     GROUP BY r.ROLE_NAME HAVING COUNT(*) > 1;
    RAISERROR(N'源角色名在 SYS_ROLE 中不唯一，无法确定要复制哪一个，脚本中止。', 16, 1);
    RETURN;
END

-- 2.2 源角色必须有权限行
IF EXISTS (SELECT 1 FROM @Plan p WHERE NOT EXISTS
           (SELECT 1 FROM SYS_PERM s WHERE s.ROLE_NO = p.SrcRoleNo))
BEGIN
    SELECT N'源角色无任何权限行' AS 问题, SrcRoleName AS 角色名, SrcRoleNo AS 角色编号
      FROM @Plan p WHERE NOT EXISTS (SELECT 1 FROM SYS_PERM s WHERE s.ROLE_NO = p.SrcRoleNo);
    RAISERROR(N'源角色在 SYS_PERM 中没有权限记录，请先确认库选对了，脚本中止。', 16, 1);
    RETURN;
END

-- 2.3 新角色名长度必须符合 SYS_ROLE.ROLE_NAME nvarchar(20)
IF EXISTS (SELECT 1 FROM @Plan WHERE LEN(NewRoleName) > 20)
BEGIN
    SELECT N'角色名超长(>20)' AS 问题, NewRoleName AS 角色名, LEN(NewRoleName) AS 长度
      FROM @Plan WHERE LEN(NewRoleName) > 20;
    RAISERROR(N'新角色名超出 SYS_ROLE.ROLE_NAME 长度上限，脚本中止。', 16, 1);
    RETURN;
END

-- 2.4 已存在的同名角色 —— 复用其 ROLE_NO，仅补齐缺失权限（幂等）
UPDATE p
   SET p.NewRoleNo = r.ROLE_NO,
       p.Action    = N'已存在，仅补权限'
  FROM @Plan p
  JOIN SYS_ROLE r ON r.ROLE_NAME = p.NewRoleName;

-- =====================================================================
-- 3. 写入
-- =====================================================================
BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @Seq int, @NewName nvarchar(20), @SrcNo nvarchar(20), @NewNo nvarchar(20);
    DECLARE @Serial decimal(18, 0);

    DECLARE curPlan CURSOR LOCAL FAST_FORWARD FOR
        SELECT Seq, NewRoleName, SrcRoleNo, NewRoleNo FROM @Plan ORDER BY Seq;

    OPEN curPlan;
    FETCH NEXT FROM curPlan INTO @Seq, @NewName, @SrcNo, @NewNo;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF @NewNo IS NULL
        BEGIN
            -- ---- 3.1 按 SeqNoRule.getSeqNo('R', 5) 的规则取号 ----
            SET @Serial = NULL;

            UPDATE SYS_NO
               SET @Serial = SERIALS = SERIALS + 1
             WHERE NO_TYPE = 'R' AND YYMM = 'R';

            IF @@ROWCOUNT = 0
            BEGIN
                INSERT INTO SYS_NO (NO_TYPE, YYMM, SERIALS) VALUES ('R', 'R', 1);
                SET @Serial = 1;
            END

            SET @NewNo = 'R' + RIGHT('00000' + CONVERT(varchar(20), CONVERT(int, @Serial)), 5);

            -- SYS_NO 与 SYS_ROLE 万一不同步时继续取下一个号，避免主键/业务键冲突
            WHILE EXISTS (SELECT 1 FROM SYS_ROLE WHERE ROLE_NO = @NewNo)
            BEGIN
                UPDATE SYS_NO
                   SET @Serial = SERIALS = SERIALS + 1
                 WHERE NO_TYPE = 'R' AND YYMM = 'R';

                SET @NewNo = 'R' + RIGHT('00000' + CONVERT(varchar(20), CONVERT(int, @Serial)), 5);
            END

            -- ---- 3.2 建角色 ----
            INSERT INTO SYS_ROLE (ROLE_NO, ROLE_NAME, IS_ENABLED, IS_ADMIN, REMARK,
                                  CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
            VALUES (@NewNo, @NewName, 'Y', 'N', NULL,
                    @OperatorId, @Now, @OperatorId, @Now);

            UPDATE @Plan SET NewRoleNo = @NewNo, Action = N'新建' WHERE Seq = @Seq;

            PRINT N'新建角色 ' + @NewName + N' -> ' + @NewNo;
        END
        ELSE
            PRINT N'角色 ' + @NewName + N' 已存在 (' + @NewNo + N')，跳过新建，只补齐缺失权限。';

        -- ---- 3.3 复制权限（只补缺，不重复插入）----
        INSERT INTO SYS_PERM (ROLE_NO, FUNCTION_ID, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
        SELECT @NewNo, s.FUNCTION_ID, @OperatorId, @Now, @OperatorId, @Now
          FROM SYS_PERM s
         WHERE s.ROLE_NO = @SrcNo
           AND NOT EXISTS (SELECT 1 FROM SYS_PERM t
                            WHERE t.ROLE_NO = @NewNo AND t.FUNCTION_ID = s.FUNCTION_ID);

        PRINT N'  -> 复制权限 ' + CONVERT(nvarchar(10), @@ROWCOUNT) + N' 条。';

        FETCH NEXT FROM curPlan INTO @Seq, @NewName, @SrcNo, @NewNo;
    END

    CLOSE curPlan;
    DEALLOCATE curPlan;

    -- =================================================================
    -- 4. 提交前核对：新角色权限必须与源角色完全一致，否则回滚
    -- =================================================================
    IF EXISTS (
        SELECT 1
          FROM @Plan p
         WHERE EXISTS (SELECT s.FUNCTION_ID FROM SYS_PERM s WHERE s.ROLE_NO = p.SrcRoleNo
                       EXCEPT
                       SELECT t.FUNCTION_ID FROM SYS_PERM t WHERE t.ROLE_NO = p.NewRoleNo)
            OR EXISTS (SELECT t.FUNCTION_ID FROM SYS_PERM t WHERE t.ROLE_NO = p.NewRoleNo
                       EXCEPT
                       SELECT s.FUNCTION_ID FROM SYS_PERM s WHERE s.ROLE_NO = p.SrcRoleNo)
    )
    BEGIN
        RAISERROR(N'新角色与源角色的权限集合不一致，已回滚。', 16, 1);
    END

    COMMIT TRANSACTION;
    PRINT N'== 提交成功 ==';
END TRY
BEGIN CATCH
    IF CURSOR_STATUS('local', 'curPlan') >= 0
    BEGIN
        CLOSE curPlan;
        DEALLOCATE curPlan;
    END
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;

    PRINT N'== 已回滚，未做任何更改 ==';
    THROW;
END CATCH

-- =====================================================================
-- 5. 结果核对（只读）
-- =====================================================================
PRINT N'';
PRINT N'== 结果一：角色记录 ==';
SELECT p.Seq           AS 序号,
       p.Action        AS 本次动作,
       r.ROLE_ID       AS ROLE_ID,
       r.ROLE_NO       AS ROLE_NO,
       r.ROLE_NAME     AS 角色名,
       r.IS_ENABLED    AS 启用,
       r.IS_ADMIN      AS 管理员,
       p.SrcRoleName   AS 参照角色,
       p.SrcRoleNo     AS 参照角色编号
  FROM @Plan p
  JOIN SYS_ROLE r ON r.ROLE_NO = p.NewRoleNo
 ORDER BY p.Seq;

PRINT N'== 结果二：权限条数比对（两列必须相等）==';
SELECT p.NewRoleName AS 新角色,
       (SELECT COUNT(*) FROM SYS_PERM WHERE ROLE_NO = p.NewRoleNo) AS 新角色权限数,
       p.SrcRoleName AS 参照角色,
       (SELECT COUNT(*) FROM SYS_PERM WHERE ROLE_NO = p.SrcRoleNo) AS 参照角色权限数
  FROM @Plan p
 ORDER BY p.Seq;

PRINT N'== 结果三：新角色权限明细 ==';
SELECT p.NewRoleName               AS 角色,
       t.FUNCTION_ID               AS FUNCTION_ID,
       f.Function_Name             AS 功能,
       f.Operate                   AS 操作
  FROM @Plan p
  JOIN SYS_PERM t ON t.ROLE_NO = p.NewRoleNo
  LEFT JOIN HUBASE_FUNCTION f ON CONVERT(nvarchar(20), f.Hubase_Function_Id) = t.FUNCTION_ID
 ORDER BY p.Seq, CONVERT(int, t.FUNCTION_ID);

PRINT N'== 结果四：孤儿权限检查（应为空）==';
SELECT p.NewRoleName AS 角色, t.FUNCTION_ID AS 在HUBASE_FUNCTION中不存在的FUNCTION_ID
  FROM @Plan p
  JOIN SYS_PERM t ON t.ROLE_NO = p.NewRoleNo
 WHERE NOT EXISTS (SELECT 1 FROM HUBASE_FUNCTION f
                    WHERE CONVERT(nvarchar(20), f.Hubase_Function_Id) = t.FUNCTION_ID);
GO

/* =====================================================================
   附一：回退脚本（仅在需要撤销本次导入时执行）
   注意：会一并删除已分配到该角色的用户关联 SYS_USER_ROLE。
   ---------------------------------------------------------------------
USE [HuData];
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;
    DECLARE @Del TABLE (ROLE_NO nvarchar(20));
    INSERT INTO @Del (ROLE_NO)
    SELECT ROLE_NO FROM SYS_ROLE WHERE ROLE_NAME IN (N'CBUK Tissue Bank', N'CBUK Bank View');

    DELETE t FROM SYS_PERM      t JOIN @Del d ON d.ROLE_NO = t.ROLE_NO;
    DELETE t FROM SYS_USER_ROLE t JOIN @Del d ON d.ROLE_NO = t.ROLE_NO;
    DELETE t FROM SYS_ROLE      t JOIN @Del d ON d.ROLE_NO = t.ROLE_NO;
COMMIT TRANSACTION;
GO
   ===================================================================== */

/* =====================================================================
   附二：把用户分配到新角色（可选，按需填写 USER_CODE 后执行）
   页面「Role Management -> Edit」也可以做同样的事。
   ---------------------------------------------------------------------
USE [HuData];
GO
DECLARE @TargetRole nvarchar(20) = N'CBUK Tissue Bank';
DECLARE @Users TABLE (USER_CODE nvarchar(50));
INSERT INTO @Users (USER_CODE) VALUES (N'xxx@crownbio.com'), (N'yyy@crownbio.com');

DECLARE @RoleNo nvarchar(20), @Op decimal(18,0), @T datetime = GETDATE();
SELECT @RoleNo = ROLE_NO FROM SYS_ROLE WHERE ROLE_NAME = @TargetRole;
SELECT TOP 1 @Op = USER_ID FROM SYS_USER WHERE IS_ADMIN = 'Y' ORDER BY USER_ID;

INSERT INTO SYS_USER_ROLE (USER_ID, ROLE_NO, CREATE_BY, CREATE_TIME, UPDATE_BY, UPDATE_TIME)
SELECT u.USER_ID, @RoleNo, @Op, @T, @Op, @T
  FROM SYS_USER u JOIN @Users x ON x.USER_CODE = u.USER_CODE
 WHERE NOT EXISTS (SELECT 1 FROM SYS_USER_ROLE r
                    WHERE r.USER_ID = u.USER_ID AND r.ROLE_NO = @RoleNo);
GO
   ===================================================================== */
