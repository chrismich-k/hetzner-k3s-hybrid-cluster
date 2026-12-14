package trino

# Entry point Trino queries (data.trino.allow, data.trino.batch). A user
# gets roles by name (data.trino.bindings.user_roles, for the password
# service accounts) or through its Keycloak groups
# (data.trino.bindings.group_roles, for OIDC logins). A user gets exactly
# the union of what its roles allow; a user without any role gets nothing.

user := input.context.identity.user

user_bound if {
	some binding in data.trino.bindings.user_roles
	binding[0] == user
}

granted_roles contains role if {
	some binding in data.trino.bindings.user_roles
	binding[0] == user
	role := binding[1]
}

granted_roles contains role if {
	some binding in data.trino.bindings.group_roles
	binding[0] in user_groups
	role := binding[1]
}

# Keycloak group paths of the user (e.g. "/trino-admin"), from the
# user-info-fetcher sidecar the Stackable operator adds to every OPA pod
# (OpaCluster clusterConfig.userInfo). Trino itself only knows the
# username (OIDC preferred_username). Same request as the operator's
# data.stackable.opa.userinfo.v1.userInfoByUsername, but with
# raise_error false: if the sidecar is down or the user is not in
# Keycloak (password service accounts), the user simply has no groups -
# and no access - instead of every decision failing. Not looked up for users bound by
# name, or while there are no group bindings at all.
user_groups := groups if {
	user != ""
	not user_bound
	count(data.trino.bindings.group_roles) > 0
	response := http.send({
		"method": "POST",
		"url": "http://127.0.0.1:9476/user",
		"body": {"username": user},
		"headers": {"Content-Type": "application/json"},
		"raise_error": false,
	})
	response.status_code == 200
	groups := {g | some g in response.body.groups}
} else := set()

# Deny by default: a user without any role may do nothing, not even run
# a query.
default allow := false

allow if {
	some role in granted_roles
	data.trino.roles[role].allow
}

# Trino's batch endpoint for Filter* ops (SHOW CATALOGS/SCHEMAS/TABLES
# etc.); without it these silently return empty results instead of
# erroring. Returns indices of the allowed filterResources - for
# FilterColumns of the columns of its single table instead.
batch contains i if {
	some role in granted_roles
	some i in data.trino.roles[role].batch
}
