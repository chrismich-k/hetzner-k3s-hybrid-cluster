<#-- Links to the Impressum and Datenschutzerklärung of the application the
     user comes from: each application serves them as /impressum and
     /datenschutz below the base URL of its Keycloak client. Without a base
     URL, or for Keycloak's own clients (their base URL points into
     Keycloak), there is no footer. -->
<#macro content>
<#assign keycloakClients = ["account", "account-console", "admin-cli",
  "broker", "realm-management", "security-admin-console"]>
<#if client?? && client.baseUrl?has_content
    && !keycloakClients?seq_contains(client.clientId)>
<#assign appUrl = client.baseUrl?remove_ending("/")>
<p class="${properties.kcLoginMainFooterHelperText!} pf-v5-u-text-align-center pf-v5-u-mt-md">
  <a href="${appUrl}/impressum">${msg("legalImprint")}</a>
  &middot;
  <a href="${appUrl}/datenschutz">${msg("legalPrivacy")}</a>
</p>
</#if>
</#macro>
