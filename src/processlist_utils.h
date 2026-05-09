#ifndef _src_processlist_utils_h
#define _src_processlist_utils_h

#include <mysql.h>
#include <glib.h>

gboolean processlist_row_has_thread_id(MYSQL_ROW row, int id_col, guint thread_id);
gboolean processlist_info_is_ftwrl_command(const gchar *info);

#endif
