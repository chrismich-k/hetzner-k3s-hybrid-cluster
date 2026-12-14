# Unit tests of the Trino policy (files/*.rego) with the example roles in
# fixture_*.rego; run from roles/opa:
#   docker run --rm -v "$PWD":/w:ro openpolicyagent/opa:<opa_product_version> test -v /w/files /w/tests
package trino_test

import data.trino

ctx(u) := {"identity": {"user": u, "groups": []}}

table(op, c, s, t) := {"operation": op, "resource": {"table": {"catalogName": c, "schemaName": s, "tableName": t}}}

test_api_reader_selects_api_view if {
	trino.allow with input as {"context": ctx("svc-api-ro"), "action": table("SelectFromColumns", "iceberg", "dataware_api", "api_balancing_cost_hourly")}
}

test_api_reader_execute_query_and_catalog if {
	trino.allow with input as {"context": ctx("svc-api-ro"), "action": {"operation": "ExecuteQuery"}}
	trino.allow with input as {"context": ctx("svc-api-ro"), "action": {"operation": "AccessCatalog", "resource": {"catalog": {"name": "iceberg"}}}}
}

test_api_reader_denied_marts if {
	not trino.allow with input as {"context": ctx("svc-api-ro"), "action": table("SelectFromColumns", "iceberg", "dataware_marts", "fct_x")}
}

test_api_reader_denied_other_catalog if {
	not trino.allow with input as {"context": ctx("svc-api-ro"), "action": {"operation": "AccessCatalog", "resource": {"catalog": {"name": "system"}}}}
}

test_api_reader_denied_writes if {
	not trino.allow with input as {"context": ctx("svc-api-ro"), "action": table("CreateTable", "iceberg", "dataware_api", "x")}
	not trino.allow with input as {"context": ctx("svc-api-ro"), "action": table("DropTable", "iceberg", "dataware_api", "api_balancing_cost_hourly")}
	not trino.allow with input as {"context": ctx("svc-api-ro"), "action": table("InsertIntoTable", "iceberg", "dataware_api", "api_balancing_cost_hourly")}
}

test_api_reader_filter_schemas if {
	result := trino.batch with input as {"context": ctx("svc-api-ro"), "action": {"operation": "FilterSchemas", "filterResources": [
		{"schema": {"catalogName": "iceberg", "schemaName": "dataware_marts"}},
		{"schema": {"catalogName": "iceberg", "schemaName": "dataware_api"}},
	]}}
	result == {1}
}

test_api_reader_filter_catalogs if {
	result := trino.batch with input as {"context": ctx("svc-api-ro"), "action": {"operation": "FilterCatalogs", "filterResources": [
		{"catalog": {"name": "system"}},
		{"catalog": {"name": "iceberg"}},
	]}}
	result == {1}
}

test_api_reader_filter_columns if {
	result := trino.batch with input as {"context": ctx("svc-api-ro"), "action": {"operation": "FilterColumns", "filterResources": [{"table": {"catalogName": "iceberg", "schemaName": "dataware_api", "tableName": "v", "columns": ["a", "b", "c"]}}]}}
	result == {0, 1, 2}
	other := trino.batch with input as {"context": ctx("svc-api-ro"), "action": {"operation": "FilterColumns", "filterResources": [{"table": {"catalogName": "iceberg", "schemaName": "dataware_marts", "tableName": "v", "columns": ["a", "b"]}}]}}
	other == set()
}

test_users_without_roles_denied if {
	not trino.allow with input as {"context": ctx("someone@example.org"), "action": {"operation": "ExecuteQuery"}}
	not trino.allow with input as {"context": ctx("someone@example.org"), "action": table("DropTable", "iceberg", "x", "y")}
	result := trino.batch with input as {"context": ctx("someone@example.org"), "action": {"operation": "FilterColumns", "filterResources": [{"table": {"catalogName": "iceberg", "schemaName": "s", "tableName": "t", "columns": ["a", "b", "c"]}}]}}
	result == set()
}

test_anonymous_denied if {
	not trino.allow with input as {"context": ctx(""), "action": {"operation": "ExecuteQuery"}}
}

test_two_roles_union if {
	trino.allow with input as {"context": ctx("two-roles"), "action": table("SelectFromColumns", "iceberg", "dataware_api", "v")}
	trino.allow with input as {"context": ctx("two-roles"), "action": table("SelectFromColumns", "iceberg", "dataware_marts", "t")}
	not trino.allow with input as {"context": ctx("two-roles"), "action": table("SelectFromColumns", "iceberg", "dataware_staging", "t")}
	result := trino.batch with input as {"context": ctx("two-roles"), "action": {"operation": "FilterSchemas", "filterResources": [
		{"schema": {"catalogName": "iceberg", "schemaName": "dataware_marts"}},
		{"schema": {"catalogName": "iceberg", "schemaName": "dataware_api"}},
		{"schema": {"catalogName": "iceberg", "schemaName": "dataware_staging"}},
	]}}
	result == {0, 1}
}

test_empty_bindings_deny_everyone if {
	not trino.allow with input as {"context": ctx("svc-api-ro"), "action": {"operation": "ExecuteQuery"}}
		with data.trino.bindings.user_roles as set()
		with data.trino.bindings.group_roles as set()
}

# user-info-fetcher answers as for a Keycloak user in the given groups
userinfo(groups) := {"status_code": 200, "body": {"id": "1", "username": "x", "groups": groups, "customAttributes": {}}}

mock_marts_reader(_) := userinfo(["/marts-readers", "/other"])

mock_admin(_) := userinfo(["/trino-admin"])

mock_no_groups(_) := userinfo([])

userinfo_other_groups(_) := userinfo(["/other"])

mock_sidecar_down(_) := {"status_code": 0, "error": {"code": "eval_http_send_network_error", "message": "connection refused"}}

test_group_member_gets_group_roles if {
	trino.allow with input as {"context": ctx("alice"), "action": table("SelectFromColumns", "iceberg", "dataware_marts", "t")}
		with http.send as mock_marts_reader
	not trino.allow with input as {"context": ctx("alice"), "action": table("SelectFromColumns", "iceberg", "dataware_api", "v")}
		with http.send as mock_marts_reader
	not trino.allow with input as {"context": ctx("alice"), "action": table("DropTable", "iceberg", "dataware_marts", "t")}
		with http.send as mock_marts_reader
	result := trino.batch with input as {"context": ctx("alice"), "action": {"operation": "FilterSchemas", "filterResources": [
		{"schema": {"catalogName": "iceberg", "schemaName": "dataware_api"}},
		{"schema": {"catalogName": "iceberg", "schemaName": "dataware_marts"}},
	]}}
		with http.send as mock_marts_reader
	result == {1}
}

test_group_admin_may_do_anything if {
	trino.allow with input as {"context": ctx("alice"), "action": table("DropTable", "iceberg", "x", "y")}
		with http.send as mock_admin
	result := trino.batch with input as {"context": ctx("alice"), "action": {"operation": "FilterColumns", "filterResources": [{"table": {"catalogName": "iceberg", "schemaName": "s", "tableName": "t", "columns": ["a", "b", "c"]}}]}}
		with http.send as mock_admin
	result == {0, 1, 2}
	tables := trino.batch with input as {"context": ctx("alice"), "action": {"operation": "FilterTables", "filterResources": [
		{"table": {"catalogName": "iceberg", "schemaName": "s", "tableName": "t"}},
		{"table": {"catalogName": "system", "schemaName": "jdbc", "tableName": "u"}},
	]}}
		with http.send as mock_admin
	tables == {0, 1}
}

test_user_without_mapped_groups_denied if {
	not trino.allow with input as {"context": ctx("bob"), "action": {"operation": "ExecuteQuery"}}
		with http.send as userinfo_other_groups
	not trino.allow with input as {"context": ctx("bob"), "action": {"operation": "ExecuteQuery"}}
		with http.send as mock_no_groups
}

test_sidecar_down_means_no_groups if {
	trino.user_groups == set() with input as {"context": ctx("alice"), "action": {"operation": "ExecuteQuery"}}
		with http.send as mock_sidecar_down
	not trino.allow with input as {"context": ctx("alice"), "action": {"operation": "ExecuteQuery"}}
		with http.send as mock_sidecar_down
}

test_users_bound_by_name_get_no_group_roles if {
	# would be an admin by group, but bindings by name win: no lookup
	not trino.allow with input as {"context": ctx("svc-api-ro"), "action": table("DropTable", "iceberg", "dataware_api", "v")}
		with http.send as mock_admin
	trino.user_groups == set() with input as {"context": ctx("svc-api-ro"), "action": {"operation": "ExecuteQuery"}}
		with http.send as mock_admin
}

test_no_lookup_without_group_bindings if {
	trino.user_groups == set() with input as {"context": ctx("alice"), "action": {"operation": "ExecuteQuery"}}
		with http.send as mock_admin
		with data.trino.bindings.group_roles as set()
}
