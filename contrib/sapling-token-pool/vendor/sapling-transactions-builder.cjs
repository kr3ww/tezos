// SPDX-License-Identifier: Apache-2.0
// Derived from @taquito/sapling 25.1.1; see README.md and NOTICE.
// Changed: CommonJS blakejs import interop and sibling module paths only.
"use strict";
var __classPrivateFieldSet = (this && this.__classPrivateFieldSet) || function (receiver, state, value, kind, f) {
    if (kind === "m") throw new TypeError("Private method is not writable");
    if (kind === "a" && !f) throw new TypeError("Private accessor was defined without a setter");
    if (typeof state === "function" ? receiver !== state || !f : !state.has(receiver)) throw new TypeError("Cannot write private member to an object whose class did not declare it");
    return (kind === "a" ? f.call(receiver, value) : f ? f.value = value : state.set(receiver, value)), value;
};
var __classPrivateFieldGet = (this && this.__classPrivateFieldGet) || function (receiver, state, kind, f) {
    if (kind === "a" && !f) throw new TypeError("Private accessor was defined without a getter");
    if (typeof state === "function" ? receiver !== state || !f : !state.has(receiver)) throw new TypeError("Cannot read private member from an object whose class did not declare it");
    return kind === "m" ? f : kind === "a" ? f.call(receiver) : f ? f.value : state.get(receiver);
};
var _SaplingTransactionBuilder_inMemorySpendingKey, _SaplingTransactionBuilder_inMemoryProvingKey, _SaplingTransactionBuilder_saplingForger, _SaplingTransactionBuilder_contractAddress, _SaplingTransactionBuilder_saplingId, _SaplingTransactionBuilder_memoSize, _SaplingTransactionBuilder_readProvider, _SaplingTransactionBuilder_saplingWrapper, _SaplingTransactionBuilder_chainId, _SaplingTransactionBuilder_saplingState;
Object.defineProperty(exports, "__esModule", { value: true });
exports.SaplingTransactionBuilder = void 0;
const buffer_1 = require("buffer");
const blakejs_1 = require("blakejs");
const nacl_1 = require("@stablelib/nacl");
const constants_1 = require("@taquito/sapling/dist/lib/constants");
const bignumber_js_1 = require("bignumber.js");
const BigNumber = bignumber_js_1.default;
const utils_1 = require("@taquito/utils");
const helpers_1 = require("@taquito/sapling/dist/lib/sapling-tx-viewer/helpers");
const sapling_state_1 = require("@taquito/sapling/dist/lib/sapling-state/sapling-state");
const sapling_module_wrapper_1 = require("@taquito/sapling/dist/lib/sapling-module-wrapper");
class SaplingTransactionBuilder {
    constructor(keys, saplingForger, saplingContractDetails, readProvider, saplingWrapper = new sapling_module_wrapper_1.SaplingWrapper()) {
        _SaplingTransactionBuilder_inMemorySpendingKey.set(this, void 0);
        _SaplingTransactionBuilder_inMemoryProvingKey.set(this, void 0);
        _SaplingTransactionBuilder_saplingForger.set(this, void 0);
        _SaplingTransactionBuilder_contractAddress.set(this, void 0);
        _SaplingTransactionBuilder_saplingId.set(this, void 0);
        _SaplingTransactionBuilder_memoSize.set(this, void 0);
        _SaplingTransactionBuilder_readProvider.set(this, void 0);
        _SaplingTransactionBuilder_saplingWrapper.set(this, void 0);
        _SaplingTransactionBuilder_chainId.set(this, void 0);
        _SaplingTransactionBuilder_saplingState.set(this, void 0);
        __classPrivateFieldSet(this, _SaplingTransactionBuilder_saplingForger, saplingForger, "f");
        __classPrivateFieldSet(this, _SaplingTransactionBuilder_contractAddress, saplingContractDetails.contractAddress, "f");
        __classPrivateFieldSet(this, _SaplingTransactionBuilder_memoSize, saplingContractDetails.memoSize, "f");
        __classPrivateFieldSet(this, _SaplingTransactionBuilder_inMemorySpendingKey, keys.saplingSigner, "f");
        __classPrivateFieldSet(this, _SaplingTransactionBuilder_inMemoryProvingKey, keys.saplingProver, "f");
        __classPrivateFieldSet(this, _SaplingTransactionBuilder_saplingState, new sapling_state_1.SaplingState(32), "f");
        __classPrivateFieldSet(this, _SaplingTransactionBuilder_saplingId, saplingContractDetails.saplingId, "f");
        __classPrivateFieldSet(this, _SaplingTransactionBuilder_saplingWrapper, saplingWrapper, "f");
        __classPrivateFieldSet(this, _SaplingTransactionBuilder_readProvider, readProvider, "f");
    }
    async createShieldedTx(saplingTransactionParams, txTotalAmount, boundData) {
        const rcm = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").randR();
        const balance = this.calculateTransactionBalance('0', txTotalAmount.toString());
        const { signature, inputs, outputs } = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").withProvingContext(async (saplingContext) => {
            const outputs = [];
            const inputs = [];
            for (const i in saplingTransactionParams) {
                const [address] = (0, utils_1.b58DecodeAndCheckPrefix)(saplingTransactionParams[i].to, [
                    utils_1.PrefixV2.SaplingAddress,
                ]);
                outputs.push(await this.prepareSaplingOutputDescription({
                    saplingContext,
                    address,
                    amount: saplingTransactionParams[i].amount,
                    memo: saplingTransactionParams[i].memo,
                    randomCommitmentTrapdoor: rcm,
                }));
            }
            const signature = await this.createBindingSignature({
                saplingContext,
                inputs,
                outputs,
                balance,
                boundData,
            });
            return { signature, inputs, outputs };
        });
        return {
            inputs,
            outputs,
            signature,
            balance,
        };
    }
    async createSaplingTx(saplingTransactionParams, txTotalAmount, boundData, chosenInputs) {
        const randomCommitmentTrapdoor = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").randR();
        const saplingViewer = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_inMemorySpendingKey, "f").getSaplingViewingKeyProvider();
        const outgoingViewingKey = await saplingViewer.getOutgoingViewingKey();
        const { signature, balance, inputs, outputs } = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").withProvingContext(async (saplingContext) => {
            const outputs = [];
            const inputs = [];
            inputs.push(...(await this.prepareSaplingSpendDescription(saplingContext, chosenInputs.inputsToSpend)));
            let sumAmountOutput = new BigNumber(0);
            for (const i in saplingTransactionParams) {
                sumAmountOutput = sumAmountOutput.plus(new BigNumber(saplingTransactionParams[i].amount));
                const [address] = (0, utils_1.b58DecodeAndCheckPrefix)(saplingTransactionParams[i].to, [
                    utils_1.PrefixV2.SaplingAddress,
                ]);
                outputs.push(await this.prepareSaplingOutputDescription({
                    saplingContext,
                    address,
                    amount: saplingTransactionParams[i].amount,
                    memo: saplingTransactionParams[i].memo,
                    randomCommitmentTrapdoor,
                    outgoingViewingKey,
                }));
            }
            if (chosenInputs.sumSelectedInputs.isGreaterThan(sumAmountOutput)) {
                const payBackAddress = (await saplingViewer.getAddress()).address;
                const [address] = (0, utils_1.b58DecodeAndCheckPrefix)(payBackAddress, [utils_1.PrefixV2.SaplingAddress]);
                const { payBackOutput, payBackAmount } = await this.createPaybackOutput({
                    saplingContext,
                    address,
                    amount: txTotalAmount.toString(),
                    memo: constants_1.DEFAULT_MEMO,
                    randomCommitmentTrapdoor: randomCommitmentTrapdoor,
                    outgoingViewingKey: outgoingViewingKey,
                }, chosenInputs.sumSelectedInputs);
                sumAmountOutput = sumAmountOutput.plus(new BigNumber(payBackAmount));
                outputs.push(payBackOutput);
            }
            const balance = this.calculateTransactionBalance(chosenInputs.sumSelectedInputs.toString(), sumAmountOutput.toString());
            const signature = await this.createBindingSignature({
                saplingContext,
                inputs,
                outputs,
                balance,
                boundData,
            });
            return { signature, balance, inputs, outputs };
        });
        return {
            inputs,
            outputs,
            signature,
            balance,
        };
    }
    // sum of values of inputs minus sums of values of output equals balance
    calculateTransactionBalance(inputTotal, outputTotal) {
        return new BigNumber(inputTotal).minus(new BigNumber(outputTotal));
    }
    async prepareSaplingOutputDescription(parametersOutputDescription) {
        const ephemeralPrivateKey = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").randR();
        const { commitmentValue, commitment, proof } = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").preparePartialOutputDescription({
            saplingContext: parametersOutputDescription.saplingContext,
            address: parametersOutputDescription.address,
            randomCommitmentTrapdoor: parametersOutputDescription.randomCommitmentTrapdoor,
            ephemeralPrivateKey,
            amount: parametersOutputDescription.amount,
        });
        const diversifier = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").getDiversifiedFromRawPaymentAddress(parametersOutputDescription.address);
        const ephemeralPublicKey = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").deriveEphemeralPublicKey(diversifier, ephemeralPrivateKey);
        const outgoingCipherKey = parametersOutputDescription.outgoingViewingKey
            ? blakejs_1.blake2b(buffer_1.Buffer.concat([
                commitmentValue,
                commitment,
                ephemeralPublicKey,
                parametersOutputDescription.outgoingViewingKey,
            ]), buffer_1.Buffer.from(constants_1.OCK_KEY), 32)
            : __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").getRandomBytes(32);
        const ciphertext = await this.encryptCiphertext({
            address: parametersOutputDescription.address,
            ephemeralPrivateKey,
            diversifier,
            outgoingCipherKey,
            amount: parametersOutputDescription.amount,
            randomCommitmentTrapdoor: parametersOutputDescription.randomCommitmentTrapdoor,
            memo: parametersOutputDescription.memo,
        });
        return {
            commitment,
            proof,
            ciphertext: {
                ...ciphertext,
                commitmentValue,
                ephemeralPublicKey,
            },
        };
    }
    async prepareSaplingSpendDescription(saplingContext, inputsToSpend) {
        const publicKeyReRandomization = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").randR();
        let stateDiff;
        if (__classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingId, "f")) {
            stateDiff = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_readProvider, "f").getSaplingDiffById({ id: __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingId, "f") }, 'head');
        }
        else {
            stateDiff = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_readProvider, "f").getSaplingDiffByContract(__classPrivateFieldGet(this, _SaplingTransactionBuilder_contractAddress, "f"), 'head');
        }
        const stateTree = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingState, "f").getStateTree(stateDiff, true);
        const saplingSpendDescriptions = [];
        for (let i = 0; i < inputsToSpend.length; i++) {
            const amount = (0, helpers_1.convertValueToBigNumber)(inputsToSpend[i].value).toString();
            const witness = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingState, "f").getWitness(stateTree, new BigNumber(inputsToSpend[i].position));
            const unsignedSpendDescription = __classPrivateFieldGet(this, _SaplingTransactionBuilder_inMemoryProvingKey, "f")
                ? await __classPrivateFieldGet(this, _SaplingTransactionBuilder_inMemoryProvingKey, "f").prepareSpendDescription({
                    saplingContext,
                    address: inputsToSpend[i].paymentAddress,
                    randomCommitmentTrapdoor: inputsToSpend[i].randomCommitmentTrapdoor,
                    publicKeyReRandomization,
                    amount,
                    root: stateDiff.root,
                    witness,
                })
                : await __classPrivateFieldGet(this, _SaplingTransactionBuilder_inMemorySpendingKey, "f").prepareSpendDescription({
                    saplingContext,
                    address: inputsToSpend[i].paymentAddress,
                    randomCommitmentTrapdoor: inputsToSpend[i].randomCommitmentTrapdoor,
                    publicKeyReRandomization,
                    amount,
                    root: stateDiff.root,
                    witness,
                });
            const unsignedSpendDescriptionBytes = __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingForger, "f").forgeUnsignedTxInput(unsignedSpendDescription);
            const hash = blakejs_1.blake2b(unsignedSpendDescriptionBytes, await this.getAntiReplay(), 32);
            const spendDescription = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_inMemorySpendingKey, "f").signSpendDescription({
                publicKeyReRandomization,
                unsignedSpendDescription,
                hash,
            });
            if (spendDescription.signature === undefined) {
                throw new Error('Spend signing failed');
            }
            saplingSpendDescriptions.push(spendDescription);
        }
        return saplingSpendDescriptions;
    }
    async encryptCiphertext(parametersCiphertext) {
        const recipientDiversifiedTransmissionKey = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").getPkdFromRawPaymentAddress(parametersCiphertext.address);
        const keyAgreement = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").keyAgreement(recipientDiversifiedTransmissionKey, parametersCiphertext.ephemeralPrivateKey);
        const keyAgreementHash = blakejs_1.blake2b(keyAgreement, buffer_1.Buffer.from(constants_1.KDF_KEY), 32);
        const nonceEnc = buffer_1.Buffer.from(__classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").getRandomBytes(24));
        const transactionPlaintext = __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingForger, "f").forgeTransactionPlaintext({
            diversifier: parametersCiphertext.diversifier,
            amount: parametersCiphertext.amount,
            randomCommitmentTrapdoor: parametersCiphertext.randomCommitmentTrapdoor,
            memoSize: __classPrivateFieldGet(this, _SaplingTransactionBuilder_memoSize, "f") * 2,
            memo: parametersCiphertext.memo,
        });
        const nonceOut = buffer_1.Buffer.from(__classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").getRandomBytes(24));
        const payloadEnc = buffer_1.Buffer.from((0, nacl_1.secretBox)(keyAgreementHash, nonceEnc, transactionPlaintext));
        const payloadOut = buffer_1.Buffer.from((0, nacl_1.secretBox)(parametersCiphertext.outgoingCipherKey, nonceOut, buffer_1.Buffer.concat([
            recipientDiversifiedTransmissionKey,
            parametersCiphertext.ephemeralPrivateKey,
        ])));
        return { payloadEnc, nonceEnc, payloadOut, nonceOut };
    }
    async createPaybackOutput(params, sumSelectedInputs) {
        const payBackAmount = sumSelectedInputs.minus(params.amount).toString();
        const payBackOutput = await this.prepareSaplingOutputDescription({
            saplingContext: params.saplingContext,
            address: params.address,
            amount: payBackAmount,
            memo: params.memo,
            randomCommitmentTrapdoor: params.randomCommitmentTrapdoor,
            outgoingViewingKey: params.outgoingViewingKey,
        });
        return { payBackOutput, payBackAmount };
    }
    async createBindingSignature(parametersBindingSig) {
        const outputs = __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingForger, "f").forgeOutputDescriptions(parametersBindingSig.outputs);
        const inputs = __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingForger, "f").forgeSpendDescriptions(parametersBindingSig.inputs);
        const transactionSigHash = blakejs_1.blake2b(buffer_1.Buffer.concat([inputs, outputs, parametersBindingSig.boundData]), await this.getAntiReplay(), 32);
        return __classPrivateFieldGet(this, _SaplingTransactionBuilder_saplingWrapper, "f").createBindingSignature(parametersBindingSig.saplingContext, parametersBindingSig.balance.toFixed(), transactionSigHash);
    }
    async getAntiReplay() {
        let chainId = __classPrivateFieldGet(this, _SaplingTransactionBuilder_chainId, "f");
        if (!chainId) {
            chainId = await __classPrivateFieldGet(this, _SaplingTransactionBuilder_readProvider, "f").getChainId();
            __classPrivateFieldSet(this, _SaplingTransactionBuilder_chainId, chainId, "f");
        }
        return buffer_1.Buffer.from(`${__classPrivateFieldGet(this, _SaplingTransactionBuilder_contractAddress, "f")}${chainId}`);
    }
}
exports.SaplingTransactionBuilder = SaplingTransactionBuilder;
_SaplingTransactionBuilder_inMemorySpendingKey = new WeakMap(), _SaplingTransactionBuilder_inMemoryProvingKey = new WeakMap(), _SaplingTransactionBuilder_saplingForger = new WeakMap(), _SaplingTransactionBuilder_contractAddress = new WeakMap(), _SaplingTransactionBuilder_saplingId = new WeakMap(), _SaplingTransactionBuilder_memoSize = new WeakMap(), _SaplingTransactionBuilder_readProvider = new WeakMap(), _SaplingTransactionBuilder_saplingWrapper = new WeakMap(), _SaplingTransactionBuilder_chainId = new WeakMap(), _SaplingTransactionBuilder_saplingState = new WeakMap();
