from pytezos.client import PyTezosClient
from tests.helpers.contracts.governance_base import GovernanceBase
from tests.helpers.utility import (
    get_build_dir,
    originate_from_file,
)
from pytezos.operation.group import OperationGroup
from pytezos.contract.call import ContractCall
from os.path import join
from tests.helpers.metadata import Metadata
from typing import Optional


class DelegatedGovernance(GovernanceBase):
    @classmethod
    def originate(self, client: PyTezosClient, custom_config=None, metadata=None) -> OperationGroup:
        """Deploys Delegated Governance"""

        metadata = metadata if metadata != None else dict()
        metadata = Metadata.make_default(**metadata)
        storage = self.make_storage(metadata, custom_config=custom_config)
        filename = join(get_build_dir(), 'delegated_governance.tz')

        print(f'file :  {filename}')
        return originate_from_file(filename, client, storage)
    
    def set_delegate(self, delegate : str, is_delegate : bool, opt_addresses: Optional[set[str]] = None) -> ContractCall:
        """Adds or removes the caller's address to the set associated with the address in the big_map"""

        return self.contract.default(delegate, is_delegate, opt_addresses)

    @staticmethod
    def make_storage(metadata, custom_config=None, last_winner=None):
        return {}