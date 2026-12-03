using System;
using System.Collections.Generic;
using System.Data;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Crownbio.Common
{
    /// <summary>
    /// SQL 安全拼接工具。
    ///
    /// 1. 优先使用参数化：<see cref="AddParam(ParamCollection, object)"/> 把值放入 ParamCollection，
    ///    返回参数名（如 "@p0"），用于 bll.Select / bll.GetCount / bll.Delete 等 DAL 查询的 Clause。
    ///
    /// 2. 只有当 Clause 作为字符串交给存储过程、由存储过程 exec(@str) 拼接执行时（GetdgXxx 系列），
    ///    无法使用参数，才使用 Str / Int / Num / Date / StrList 生成安全的 SQL 字面量。
    ///
    /// 3. 动态列名、排序字段只能用 Identifier / OrderBy 做白名单校验，不能直接拼接请求参数。
    /// </summary>
    public static class SqlSafe
    {
        private static readonly Regex IdentifierRegex = new Regex(@"^[A-Za-z_][A-Za-z0-9_]{0,127}$", RegexOptions.Compiled);
        private static readonly Regex AggregateRegex = new Regex(@"^(?:MAX|MIN|COUNT|SUM|AVG)\(([^()\s]+)\)$", RegexOptions.Compiled | RegexOptions.IgnoreCase);
        private static readonly Regex QualifiedIdentifierRegex = new Regex(@"^[A-Za-z_][A-Za-z0-9_]{0,127}(\.[A-Za-z_][A-Za-z0-9_]{0,127})?$", RegexOptions.Compiled);

        #region 参数化

        /// <summary>
        /// 新增一个参数并返回参数名（含 @）。参数名按集合内序号生成：@p0、@p1 ...
        /// </summary>
        public static string AddParam(this ParamCollection paras, object value)
        {
            return AddParam(paras, value, InferDbType(value));
        }

        public static string AddParam(this ParamCollection paras, object value, DbType dbType)
        {
            if (paras == null) throw new ArgumentNullException("paras");
            string name = NextName(paras);
            paras.Add(new ParamData(name, dbType, value ?? DBNull.Value));
            return "@" + name;
        }

        /// <summary>
        /// 新增 LIKE '%value%' 参数（保留原有通配语义：用户输入的 % _ 仍按通配符处理）
        /// </summary>
        public static string AddLikeParam(this ParamCollection paras, string value)
        {
            return AddParam(paras, "%" + (value ?? "") + "%", DbType.String);
        }

        /// <summary>
        /// 为 IN (...) 生成参数列表，返回 "@p0,@p1,..."；values 为空时返回 "NULL"（IN (NULL) 不匹配任何行）
        /// </summary>
        public static string AddInParams(this ParamCollection paras, IEnumerable<string> values)
        {
            List<string> names = new List<string>();
            if (values != null)
            {
                foreach (string v in values)
                {
                    names.Add(AddParam(paras, v, DbType.String));
                }
            }
            return names.Count == 0 ? "NULL" : string.Join(",", names.ToArray());
        }

        private static string NextName(ParamCollection paras)
        {
            int i = paras.Count;
            string name;
            do
            {
                name = "p" + i.ToString(CultureInfo.InvariantCulture);
                i++;
            } while (paras.Exists(p => string.Equals(p.ParamName, name, StringComparison.OrdinalIgnoreCase)));
            return name;
        }

        private static DbType InferDbType(object value)
        {
            if (value == null || value is DBNull) return DbType.String;
            if (value is int) return DbType.Int32;
            if (value is long) return DbType.Int64;
            if (value is short) return DbType.Int16;
            if (value is decimal) return DbType.Decimal;
            if (value is double) return DbType.Double;
            if (value is float) return DbType.Single;
            if (value is bool) return DbType.Boolean;
            if (value is DateTime) return DbType.DateTime;
            if (value is Guid) return DbType.Guid;
            return DbType.String;
        }

        #endregion

        #region 动态 SQL 字面量（仅用于交给存储过程 exec(@str) 的 Clause）

        /// <summary>
        /// 字符串字面量：N'...'，单引号加倍；
        /// 非 ASCII 字符只保留中日韩汉字、全角字符以外的常用字母（Latin-1），其余替换为 '?'，
        /// 防止 nvarchar 转 varchar 时的 best-fit 映射把 Unicode 引号（如 U+02BC）还原为 ASCII 单引号。
        /// </summary>
        public static string Str(object value)
        {
            if (value == null || value is DBNull) return "NULL";
            return "N'" + StrInner(value) + "'";
        }

        /// <summary>
        /// 只做转义、不加外层引号：单引号加倍，不安全的非 ASCII 字符替换为 '?'。
        /// 用于传给“在存储过程内部把参数拼进动态 SQL 的引号中”的存储过程参数（如 getProjectBooking 的 @searchModelID），
        /// 使存储过程拼出的字面量与原值一致且无法闭合引号。
        /// </summary>
        public static string StrInner(object value)
        {
            if (value == null || value is DBNull) return "";
            string s = Convert.ToString(value, CultureInfo.InvariantCulture);
            StringBuilder sb = new StringBuilder(s.Length + 3);
            foreach (char c in s)
            {
                if (c == '\'')
                {
                    sb.Append("''");
                }
                else if (c == '\0')
                {
                    // 丢弃
                }
                else if (c < 0x80)
                {
                    sb.Append(c);
                }
                else if (IsSafeNonAscii(c))
                {
                    sb.Append(c);
                }
                else
                {
                    sb.Append('?');
                }
            }
            return sb.ToString();
        }

        /// <summary>
        /// LIKE N'%value%' 字面量（保留原有通配语义）
        /// </summary>
        public static string Like(object value)
        {
            return Str("%" + Convert.ToString(value, CultureInfo.InvariantCulture) + "%");
        }

        /// <summary>
        /// 整数字面量；不是整数时抛出 FormatException
        /// </summary>
        public static string Int(object value)
        {
            long n = long.Parse(Convert.ToString(value, CultureInfo.InvariantCulture).Trim(), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture);
            return n.ToString(CultureInfo.InvariantCulture);
        }

        /// <summary>
        /// 数值字面量；不是数字时抛出 FormatException
        /// </summary>
        public static string Num(object value)
        {
            decimal n = decimal.Parse(Convert.ToString(value, CultureInfo.InvariantCulture).Trim(), NumberStyles.Number, CultureInfo.InvariantCulture);
            return n.ToString(CultureInfo.InvariantCulture);
        }

        /// <summary>
        /// 日期时间字面量 'yyyy-MM-ddTHH:mm:ss.fff'（ISO 8601，与区域设置无关）；不是日期时抛出 FormatException
        /// </summary>
        public static string Date(object value)
        {
            DateTime d = value is DateTime ? (DateTime)value : Convert.ToDateTime(Convert.ToString(value, CultureInfo.InvariantCulture).Trim(), CultureInfo.CurrentCulture);
            return "'" + d.ToString("yyyy-MM-ddTHH:mm:ss.fff", CultureInfo.InvariantCulture) + "'";
        }

        /// <summary>
        /// IN 列表字面量：N'a',N'b'；为空时返回 NULL
        /// </summary>
        public static string StrList(IEnumerable<string> values)
        {
            List<string> items = new List<string>();
            if (values != null)
            {
                foreach (string v in values)
                {
                    items.Add(Str(v));
                }
            }
            return items.Count == 0 ? "NULL" : string.Join(",", items.ToArray());
        }

        /// <summary>
        /// 整数 IN 列表字面量：1,2,3；任一项不是整数时抛出 FormatException；为空时返回 NULL
        /// </summary>
        public static string IntList(IEnumerable<string> values)
        {
            List<string> items = new List<string>();
            if (values != null)
            {
                foreach (string v in values)
                {
                    if (string.IsNullOrWhiteSpace(v)) continue;
                    items.Add(Int(v));
                }
            }
            return items.Count == 0 ? "NULL" : string.Join(",", items.ToArray());
        }

        private static bool IsSafeNonAscii(char c)
        {
            // Latin-1 字母（不含 × ÷）
            if (c >= 0xC0 && c <= 0xFF && c != 0xD7 && c != 0xF7) return true;
            // CJK 统一汉字及扩展 A
            if (c >= 0x4E00 && c <= 0x9FFF) return true;
            if (c >= 0x3400 && c <= 0x4DBF) return true;
            // 常用中文标点（。，、；：？！“”‘’ 以外的引号类字符除外）
            if (c == '。' || c == '，' || c == '、' || c == '；' || c == '：' || c == '？' || c == '！' || c == '（' || c == '）') return true;
            // 希腊字母（基因/实验数据中常见 α β γ μ）
            if (c >= 0x0391 && c <= 0x03C9) return true;
            // 常用符号 ° ± µ ²
            if (c == '°' || c == '±' || c == 'µ' || c == '²' || c == '³') return true;
            return false;
        }

        #endregion

        #region 标识符 / 排序

        /// <summary>
        /// 是否是合法的列名/表名（字母、数字、下划线，可带一个 "表." 前缀）
        /// </summary>
        public static bool IsIdentifier(string name)
        {
            return !string.IsNullOrEmpty(name) && QualifiedIdentifierRegex.IsMatch(name);
        }

        /// <summary>
        /// 校验列名，不合法时抛出 ArgumentException；返回原值
        /// </summary>
        public static string Identifier(string name)
        {
            if (string.IsNullOrEmpty(name) || !QualifiedIdentifierRegex.IsMatch(name))
            {
                throw new ArgumentException("Invalid SQL identifier.");
            }
            return name;
        }

        /// <summary>
        /// 生成 "列名 ASC|DESC"；sort 不是合法列名时返回 fallback（可为空字符串），order 仅接受 asc/desc
        /// </summary>
        public static string OrderBy(string sort, string order, string fallback)
        {
            if (string.IsNullOrEmpty(sort) || !QualifiedIdentifierRegex.IsMatch(sort.Trim()))
            {
                return fallback ?? "";
            }
            string dir = string.Equals((order ?? "").Trim(), "desc", StringComparison.OrdinalIgnoreCase) ? "DESC" : "ASC";
            return sort.Trim() + " " + dir;
        }

        /// <summary>
        /// 校验完整排序子句（不含 ORDER BY），如 "A.COL1 desc, COL2"；
        /// 只允许 列名 [ASC|DESC] 以逗号分隔
        /// </summary>
        public static bool IsSafeSortClause(string sort)
        {
            if (string.IsNullOrWhiteSpace(sort)) return true;
            foreach (string part in sort.Split(','))
            {
                string[] tokens = part.Trim().Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
                if (tokens.Length == 0 || tokens.Length > 2) return false;
                string col = tokens[0];
                // 允许聚合排序：MAX(SYS_PERM.FUNCTION_ID)（登录时加载权限的 SelectGroup 使用）
                Match agg = AggregateRegex.Match(col);
                if (agg.Success) col = agg.Groups[1].Value;
                col = col.Trim('[', ']');
                if (!QualifiedIdentifierRegex.IsMatch(col.Replace("].[", "."))) return false;
                if (tokens.Length == 2 && !tokens[1].Equals("asc", StringComparison.OrdinalIgnoreCase) && !tokens[1].Equals("desc", StringComparison.OrdinalIgnoreCase)) return false;
            }
            return true;
        }

        #endregion
    }
}
