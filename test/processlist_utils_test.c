#include <glib.h>
#include <mysql.h>

#include "common.h"
#include "src/processlist_utils.h"

static void test_processlist_info_is_ftwrl_command(void) {
  g_assert_false(processlist_info_is_ftwrl_command(NULL));
  g_assert_false(processlist_info_is_ftwrl_command(""));
  g_assert_false(processlist_info_is_ftwrl_command("SELECT 1"));
  g_assert_true(processlist_info_is_ftwrl_command(FLUSH_TABLES_WITH_READ_LOCK));
  g_assert_true(processlist_info_is_ftwrl_command(FLUSH_NO_WRITE_TO_BINLOG_TABLES));
}

static void test_processlist_row_has_thread_id(void) {
  char valid_id[] = "123";
  char invalid_id[] = "abc";
  char *valid_row[] = { valid_id, NULL };
  char *invalid_row[] = { invalid_id, NULL };
  char *null_id_row[] = { NULL, NULL };
  MYSQL_ROW row = valid_row;
  MYSQL_ROW invalid = invalid_row;
  MYSQL_ROW null_id = null_id_row;

  g_assert_true(processlist_row_has_thread_id(row, 0, 123));
  g_assert_false(processlist_row_has_thread_id(row, 0, 456));
  g_assert_false(processlist_row_has_thread_id(row, -1, 123));
  g_assert_false(processlist_row_has_thread_id(invalid, 0, 123));
  g_assert_false(processlist_row_has_thread_id(null_id, 0, 123));
  g_assert_false(processlist_row_has_thread_id(NULL, 0, 123));
}

int main(int argc, char **argv) {
  g_test_init(&argc, &argv, NULL);
  g_test_add_func("/processlist/info_is_ftwrl_command", test_processlist_info_is_ftwrl_command);
  g_test_add_func("/processlist/row_has_thread_id", test_processlist_row_has_thread_id);
  return g_test_run();
}
