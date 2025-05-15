from tests.base import BaseTestCase
from tests.helpers.errors import (
    NO_VOTING_POWER
)
from tests.helpers.utility import pkh

class DelegatedGovernanceSetDelegateTestCase(BaseTestCase):
    def test_should_fail_if_no_power_voting(self) -> None:
        no_baker = self.bootstrap_no_baker()
        delegate_address = self.bootstrap_no_baker()
        governance = self.deploy_delegated_governance()

        delegate_pkh = pkh(delegate_address)

        with self.raisesMichelsonError(NO_VOTING_POWER):
            governance.using(no_baker).set_delegate(delegate_pkh, True, None).send()

    def test_should_delegate_with_whitelist(self) -> None:
        baker = self.bootstrap_baker()
        delegate = self.bootstrap_no_baker()
        governance = self.deploy_delegated_governance()
        etherlink = self.deploy_kernel_governance(custom_config={"delegation_contract": governance.address})

        baker_pkh = pkh(baker)
        delegate_pkh = pkh(delegate)

        whitelist = {etherlink.address}

        governance.using(baker).set_delegate(delegate_pkh, True, whitelist).send()
        self.bake_block()

        assert governance.is_delegate(delegate_pkh, baker_pkh, etherlink.address)
        delegates = governance.list_delegates(delegate_pkh, etherlink.address)
        assert baker_pkh in delegates
    
    def test_should_delegate_to_same_address_for_two_bakers_with_whitelist(self) -> None:
        baker = self.bootstrap_baker()
        baker2 = self.bootstrap_baker()
        delegate = self.bootstrap_no_baker()
        governance = self.deploy_delegated_governance()
        etherlink = self.deploy_kernel_governance(custom_config={"delegation_contract": governance.address})

        baker_pkh = pkh(baker)
        baker2_pkh = pkh(baker2)
        delegate_pkh = pkh(delegate)

        whitelist = {etherlink.address}

        governance.using(baker).set_delegate(delegate_pkh, True, whitelist).send()
        self.bake_block()

        governance.using(baker2).set_delegate(delegate_pkh, True, whitelist).send()
        self.bake_block()

        assert governance.is_delegate(delegate_pkh, baker_pkh, etherlink.address)
        assert governance.is_delegate(delegate_pkh, baker2_pkh, etherlink.address)
        delegates = governance.list_delegates(delegate_pkh, etherlink.address)
        assert baker_pkh, baker2_pkh in delegates

    def test_should_delegate_with_blacklist(self) -> None:
        baker = self.bootstrap_baker()
        delegate = self.bootstrap_no_baker()
        governance = self.deploy_delegated_governance()
        etherlink = self.deploy_kernel_governance(custom_config={"delegation_contract": governance.address})

        baker_pkh = pkh(baker)
        delegate_pkh = pkh(delegate)

        blacklist = {etherlink.address}

        governance.using(baker).set_delegate(delegate_pkh, False, blacklist).send()
        self.bake_block()

        assert not governance.is_delegate(delegate_pkh, baker_pkh, etherlink.address)
        delegates = governance.list_delegates(delegate_pkh, etherlink.address)
        assert baker_pkh not in delegates

    def test_should_remove_delegate(self) -> None:
        baker = self.bootstrap_baker()
        delegate = self.bootstrap_no_baker()
        governance = self.deploy_delegated_governance()

        baker_pkh = pkh(baker)
        delegate_pkh = pkh(delegate)

        governance.using(baker).set_delegate(delegate_pkh, True, None).send()
        self.bake_block()

        assert governance.is_delegate(delegate_pkh, baker_pkh, None)

        governance.using(baker).set_delegate(delegate_pkh, False, None).send()
        self.bake_block()

        assert not governance.is_delegate(delegate_pkh, baker_pkh, None)

    def test_should_update_delegate_whitelist(self) -> None:
        baker = self.bootstrap_baker()
        delegate = self.bootstrap_no_baker()
        governance = self.deploy_delegated_governance()
        etherlink = self.deploy_kernel_governance(custom_config={"delegation_contract": governance.address})
        sequencer = self.deploy_sequencer_governance(custom_config={"delegation_contract": governance.address})

        baker_pkh = pkh(baker)
        delegate_pkh = pkh(delegate)

        whitelist1 = {etherlink.address}
        whitelist2 = {sequencer.address}

        governance.using(baker).set_delegate(delegate_pkh, True, whitelist1).send()
        self.bake_block()

        assert governance.is_delegate(delegate_pkh, baker_pkh, etherlink.address)
        assert not governance.is_delegate(delegate_pkh, baker_pkh, sequencer.address)

        governance.using(baker).set_delegate(delegate_pkh, True, whitelist2).send()
        self.bake_block()

        assert not governance.is_delegate(delegate_pkh, baker_pkh, etherlink.address)
        assert governance.is_delegate(delegate_pkh, baker_pkh, sequencer.address)

    def test_delegate_for_all_contracts(self) -> None:
        baker = self.bootstrap_baker()
        delegate = self.bootstrap_no_baker()
        governance = self.deploy_delegated_governance()

        baker_pkh = pkh(baker)
        delegate_pkh = pkh(delegate)

        governance.using(baker).set_delegate(pkh(delegate), True, None).send()
        self.bake_block()

        assert governance.is_delegate(delegate_pkh, baker_pkh, None)
    
    def test_should_cleanup_delegate_map_when_empty(self) -> None:
       baker = self.bootstrap_baker()
       delegate = self.bootstrap_no_baker()
       governance = self.deploy_delegated_governance()

       baker_pkh = pkh(baker)
       delegate_pkh = pkh(delegate)

       governance.using(baker).set_delegate(delegate_pkh, True, None).send()
       self.bake_block()

       assert governance.is_delegate(delegate_pkh, baker_pkh, None)

       governance.using(baker).set_delegate(delegate_pkh, False, None).send()
       self.bake_block()

       assert not governance.is_delegate(delegate_pkh, baker_pkh, None)
       assert governance.list_delegates(delegate_pkh, None) == []