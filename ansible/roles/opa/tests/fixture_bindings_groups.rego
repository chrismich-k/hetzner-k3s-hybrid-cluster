# Test fixture for trino_test.rego (not deployed)
package trino.bindings

group_roles contains binding if some binding in [["/marts-readers", "marts_reader"], ["/trino-admin", "admin"]]
