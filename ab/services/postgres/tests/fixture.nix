{
  lib,
  credential,
}: let
  compile = import ../policy.nix {inherit lib;};
  registry = {
    services.local = {};
    endpointForService = _: {address = "127.0.0.1";};
  };
  connection = {
    from.services = ["local"];
    auth = {
      method = "scram-sha-256";
      passwordFile = credential;
    };
  };
  base = {
    inherit registry;
    declarations = [
      {
        databases = {
          certdb = {
            owner = "certapp";
            connections.certapp = {
              from.services = ["local"];
              auth.identity = "certapp.fixture";
            };
          };
          passworddb = {
            owner = "passwordapp";
            connections.passwordapp = connection;
            schemas.events.owner = "passwordapp";
            extensions = ["pgcrypto"];
          };
          umami = {
            owner = "umami_owner";
            connections = {
              umami_owner = connection;
              umami = {
                from.services = ["local"];
                auth = {
                  method = "scram-sha-256";
                  passwordUrlFile = "${credential}-url";
                };
              };
            };
            extensions = ["pgcrypto"];
          };
          reporting = {
            owner = "reportowner";
            connections = {
              reportowner = connection;
              reader = connection;
            };
            grants.reader.select = ["public.totals"];
          };
          combineddb = {
            owner = "combinedapp";
            connections.combinedapp =
              connection
              // {
                auth =
                  connection.auth
                  // {
                    clientcert = "verify-full";
                  };
              };
          };
          trustdb = {
            owner = "trustapp";
            connections.trustapp = {
              from.services = ["local"];
              auth = {
                method = "trust";
                clientcert = "verify-ca";
              };
            };
          };
          otherdb = {
            owner = "otherapp";
            connections = {
              otherapp = connection;
              passwordapp = connection;
            };
          };
          disabled = {
            owner = "disabledapp";
            provision = false;
            connections.disabledapp.from.services = ["local"];
          };
        };
      }
    ];
    clusterConnections.postgres = {
      databases = "all";
      from.services = ["local"];
      auth.identity = "admin.fixture";
    };
  };
  policy = compile base;
  invalid = changes: !(builtins.tryEval (builtins.deepSeq (compile (base // changes)) true)).success;
in
  assert invalid {declarations = base.declarations ++ base.declarations;};
  assert invalid {
    declarations = [
      {
        databases.bad = {
          owner = "bad";
          connections.bad = {from.services = ["unknown"];};
        };
      }
    ];
  };
  assert invalid {
    declarations = [
      {
        databases.bad = {
          owner = "bad";
          connections.bad = {
            from.services = ["local"];
            auth.method = "trust";
          };
        };
      }
    ];
  };
  assert invalid {
    declarations = [
      {
        databases.bad = {
          owner = "bad";
          connections.bad = {
            from.services = ["local"];
            auth.method = "scram-sha-256";
          };
        };
      }
    ];
  };
  assert invalid {declarations = [{databases.bad = {owner = "postgres";};}];};
  assert policy.roles.passwordapp.login;
  assert !(policy.roles ? disabledapp);
  assert lib.hasInfix "host all disabledapp all reject" policy.hba;
  assert lib.hasInfix "certapp.fixture certapp" policy.ident; policy
