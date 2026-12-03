using System;
using System.Transactions;
using System.Data;
using System.Data.SqlClient;
using System.Collections;
using System.Collections.Generic;
using System.Text;
using Crownbio.Model;
using Crownbio.DAL;
using Crownbio.Utility;
using Crownbio.Language;
using Crownbio.Common;

namespace Crownbio.BLL
{
    public class SeqNoRule
    {
        /// <summary>
        /// 返回指定类型的序列号
        /// </summary>
        /// <param name="noType"></param>
        /// <returns></returns>
        public static string getSeqNo(string noType)
        {
            string yymm = DbHelperSQL.GetDBSystemDatetime().ToString("yyMM");
            decimal seq = NextSerial(noType, yymm);
            string seqNo = "" + seq;
            while (seqNo.Length < 5)
            {
                seqNo = "0" + seqNo;
            }
            return noType + yymm + seqNo;
        }


        /// <summary>
        /// 返回某一类的代码编码
        /// </summary>
        /// <param name="noType"></param>
        /// <param name="yymm"></param>
        /// <param name="CodeLen"></param>
        /// <returns></returns>
        public static string getSeqNo(string noType, int CodeLen)
        {
            decimal seq = NextSerial(noType, noType);
            string seqNo = "" + seq;
            while (seqNo.Length < CodeLen)
            {
                seqNo = "0" + seqNo;
            }
            return noType + seqNo;
        }


        /// <summary>
        /// 取 SYS_NO 中 (NO_TYPE, YYMM) 的下一个序号并保存（参数化查询）
        /// </summary>
        private static decimal NextSerial(string noType, string yymm)
        {
            SqlParameter[] keys = {
                new SqlParameter("@NO_TYPE", SqlDbType.NVarChar, 50) { Value = (object)noType ?? DBNull.Value },
                new SqlParameter("@YYMM", SqlDbType.NVarChar, 50) { Value = (object)yymm ?? DBNull.Value } };
            object seq_no = DbHelperSQL.GetSingle("select SERIALS from SYS_NO where YYMM=@YYMM AND NO_TYPE=@NO_TYPE", keys);
            decimal seq;
            string sql;
            if (seq_no == null || seq_no is DBNull)
            {
                sql = "Insert into SYS_NO(NO_TYPE,YYMM,SERIALS) values(@NO_TYPE,@YYMM,1)";
                seq = 1;
            }
            else
            {
                seq = Convert.ToDecimal(seq_no) + 1;
                sql = "Update SYS_NO set SERIALS=@SERIALS WHERE NO_TYPE=@NO_TYPE AND YYMM=@YYMM";
            }
            DbHelperSQL.ExecuteSql(sql,
                new SqlParameter("@NO_TYPE", SqlDbType.NVarChar, 50) { Value = (object)noType ?? DBNull.Value },
                new SqlParameter("@YYMM", SqlDbType.NVarChar, 50) { Value = (object)yymm ?? DBNull.Value },
                new SqlParameter("@SERIALS", SqlDbType.Decimal) { Value = seq });
            return seq;
        }

        /// <summary>
        /// tableName / keyField / seqField 为调用方传入的常量标识符（会校验），keyValue 参数化
        /// </summary>
        public static int MaxSeqNo(string tableName, string keyField, string keyValue, string seqField)
        {
            SqlSafe.Identifier(tableName);
            SqlSafe.Identifier(keyField);
            SqlSafe.Identifier(seqField);
            StringBuilder SqlBuider = new StringBuilder();

            SqlBuider.Append("SELECT ");
            SqlBuider.Append(" MAX(convert(int,");
            SqlBuider.Append(seqField);
            SqlBuider.Append(")) ");
            SqlBuider.Append(" FROM ");
            SqlBuider.Append(tableName);
            SqlBuider.Append(" WHERE ");
            SqlBuider.Append(keyField);
            SqlBuider.Append(" =@keyValue ");

            object Seq = DbHelperSQL.GetSingle(SqlBuider.ToString(), new SqlParameter("@keyValue", (object)keyValue ?? DBNull.Value));
            if (Seq != null && !(Seq is DBNull))
                return int.Parse(Seq.ToString());
            else
                return 0;
        }

        public static decimal getFileSeq(string ProjectCode, string fileType)
        {
            StringBuilder SqlBuider = new StringBuilder();

            SqlBuider.Append("SELECT ");
            SqlBuider.Append(" MAX(");
            SqlBuider.Append(" REMARK ");
            SqlBuider.Append(") ");
            SqlBuider.Append(" FROM ");
            SqlBuider.Append(" APP_FILE ");
            SqlBuider.Append(" WHERE ");
            SqlBuider.Append(" PROJECT_CODE =@ProjectCode ");
            SqlBuider.Append(" AND FILE_TYPE =@FileType ");

            object Seq = DbHelperSQL.GetSingle(SqlBuider.ToString(),
                new SqlParameter("@ProjectCode", (object)ProjectCode ?? DBNull.Value),
                new SqlParameter("@FileType", (object)fileType ?? DBNull.Value));
            if (Seq != null && !(Seq is DBNull))
                return decimal.Parse(Seq.ToString()) + 1;
            else
                return 1;
        }

    }
}
