#include <errno.h>
#include <stdlib.h>

#include "processlist_utils.h"
#include "common.h"

gboolean processlist_row_has_thread_id(MYSQL_ROW row, int id_col, guint thread_id) {
  char *endptr = NULL;
  unsigned long parsed_id;

  if (row == NULL || id_col < 0 || row[id_col] == NULL) {
    return FALSE;
  }

  errno = 0;
  parsed_id = strtoul(row[id_col], &endptr, 10);
  if (errno != 0 || endptr == row[id_col] || (endptr != NULL && *endptr != '\0')) {
    return FALSE;
  }

  return parsed_id == thread_id;
}

gboolean processlist_info_is_ftwrl_command(const gchar *info) {
  if (info == NULL) {
    return FALSE;
  }

  return g_ascii_strcasecmp(FLUSH_TABLES_WITH_READ_LOCK, info) == 0 ||
         g_ascii_strcasecmp(FLUSH_NO_WRITE_TO_BINLOG_TABLES, info) == 0;
}
