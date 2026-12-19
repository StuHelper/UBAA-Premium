use super::*;
use crate::domain::{ReadonlyFeature, RoutePolicy};
use crate::error::ErrorCode;
#[tokio::test]
async fn campus_card_recovery_needs_direct_even_when_portal_is_on_webvpn() {
    use crate::connection::{GatewayProbe, NetworkState};
    use crate::ports::{HttpRequest, HttpResponse, HttpTransport};
    use crate::session::FileSessionStore;

    struct Unused;
    #[async_trait::async_trait]
    impl HttpTransport for Unused {
        async fn execute(&self, _: HttpRequest) -> Result<HttpResponse> {
            panic!("本用例不执行联网请求");
        }
    }
    impl GatewayProbe for Unused {
        fn probe(&self, _: std::time::Duration) -> NetworkState {
            panic!("显式路线不应探测校园网");
        }
    }
    let root = crate::test_tmp::test_temp_dir("campus_card").unwrap();
    let mut config = crate::config::RouteConfig::default();
    config.replace_default_policy(RoutePolicy::WebVpn);
    let client = UbaaClient::with_routing(
        Unused,
        Unused,
        FileSessionStore::new(&root).unwrap(),
        config,
        Unused,
    )
    .unwrap();
    for (operation, mode) in [
        (Operation::CampusCard, ConnectionMode::Direct),
        (
            Operation::Feature(ReadonlyFeature::Portal),
            ConnectionMode::WebVpn,
        ),
    ] {
        let route = client.resolve_recovery_operation(operation).await.unwrap();
        assert_eq!(route.mode, mode);
    }
    let failure = client.campus_card_recharge(10, "icbc").await.err().unwrap();
    assert_eq!(failure.code, ErrorCode::AuthenticationRequired);

    let _busy = client.campus_card_payment.try_lock().unwrap();
    let failure = client.campus_card_recharge(10, "icbc").await.err().unwrap();
    assert_eq!(failure.code, ErrorCode::BusinessUnavailable);
}
