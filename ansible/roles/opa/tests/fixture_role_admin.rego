# Test fixture for trino_test.rego (not deployed)
package trino.roles.admin

import data.trino.lib

allow := true
batch contains i if some i in lib.filter_all
