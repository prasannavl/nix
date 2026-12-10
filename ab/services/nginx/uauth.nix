# uauth's public routes and private authorization contract.
{
  lib,
  validatePlainUpstreamValue,
  mkLocationSecurityHeaderIncludes,
  httpsOrigin,
  hideUpstreamCacheHeaders,
}: let
  transport = auth: let
    origin = httpsOrigin (auth.publicOrigin or null);
    credential = auth.credentialIncludeFile or null;
    upstream = validatePlainUpstreamValue "uauth.upstream" auth.upstream;
  in
    assert origin != null;
    assert credential != null && builtins.match "/run/[a-zA-Z0-9_./-]+" credential != null;
    assert !(lib.hasInfix "/../" credential);
    assert lib.hasSuffix "/nginx-proxy.conf" credential; {
      inherit upstream;
      headers = ''
        access_log off;
        ${mkLocationSecurityHeaderIncludes {
          useUpstreamCsp = true;
          useUpstreamReferrer = true;
        }}
        set $uauth_proxy_key "";
        include ${lib.removeSuffix ".conf" credential}.[c]onf;
        proxy_set_header X-Uauth-Proxy-Key $uauth_proxy_key;
        proxy_set_header Host ${origin.authority};
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-Host "";
        proxy_set_header X-Forwarded-Proto "";
        proxy_set_header X-Forwarded-For "";
        proxy_set_header Forwarded "";
        proxy_set_header Authorization "";
        ${hideUpstreamCacheHeaders}
        add_header Cache-Control "private, no-store" always;
      '';
    };
in {
  locations = auth: let
    connection = transport auth;
  in ''
    location ^~ /auth/ {
        ${connection.headers}
        proxy_pass http://${connection.upstream};
    }

    location ^~ /api/auth/ {
        ${connection.headers}
        proxy_pass http://${connection.upstream};
    }

    location @uauth_login {
        absolute_redirect off;
        ${mkLocationSecurityHeaderIncludes {responseHeaders = ["Cache-Control"];}}
        if ($oauth2_login_redirect_allowed = 0) { return 401; }
        add_header Cache-Control "private, no-store" always;
        return 302 /auth/login?rd=$request_uri;
    }
  '';

  checkLocation = auth: path: let
    connection = transport auth;
    policy = auth.policy or "approved";
  in
    assert builtins.elem policy ["approved" "admin"]; ''
      location = ${path} {
          internal;
          client_max_body_size 0;
          ${connection.headers}
          proxy_pass http://${connection.upstream}/internal/authorize;
          proxy_pass_request_body off;
          proxy_method GET;
          proxy_set_header Content-Length "";
          proxy_set_header X-Uauth-Policy "${policy}";
      }
    '';
}
