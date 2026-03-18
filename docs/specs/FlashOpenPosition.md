
## 7. Close/Remove Position Logic

The "Flash Close" feature allows users to close or reduce their leveraged positions by using a flash loan to pay off the debt first, and then repaying the flash loan with the withdrawn collateral.

### 7.1 Entry Point: `closeOrRemovePositionFlashLoanV2`

**Inputs:**
- `params`: `ConvertOutParams` struct for converting withdrawn collateral to target token.
- `pool`: Address of the fx position pool.
- `positionId`: Index of the position.
- `amountOut`: Amount of collateral to withdraw from the position (used in partial close).
- `borrowAmount`: Amount of collateral token to borrow via flash loan (used to swap for fxUSD).
- `data`: Encoded callback data.

**Execution Steps:**
1.  **Flash Loan Initiation**: Calls `_invokeFlashLoan` to borrow `borrowAmount` of collateral token.
    -   **Callback Payload**: Encodes `(pool, positionId, amountOut, borrowAmount, msg.sender, data)`.
2.  **Post-Callback Processing**:
    -   The callback execution ensures the debt is repaid and collateral is withdrawn to the Router.
    -   The flash loan is repaid (Morpho pulls `borrowAmount`).
    -   **Conversion**: The remaining balance of collateral token on the Router is converted to the target token using `LibRouter.convertAndTransferOut`.
    -   **Revenue**: Any extra `fxUSD` left is sent to the revenue pool.

### 7.2 Callback: `onCloseOrRemovePositionFlashLoanV2`

**Logic Flow:**
1.  **Swap for Repayment**:
    -   The Router holds `borrowAmount` of collateral token (from flash loan).
    -   Swaps `borrowAmount` of collateral token -> `fxUSD` using `swapTarget`.
    -   This `fxUSD` will be used to repay the position's debt.

2.  **Position Operation**:
    -   **Transfer Position**: Transfers NFT from user to Router.
    -   **Repay & Withdraw**:
        -   If `fxUSDAmount` (from `data`) >= Position's Debt: Closes the position entirely (`operate` with `type(int256).min`).
        -   Otherwise: Reduces position (`operate` with `-amount` collateral and `-fxUSDAmount` debt).
    -   **Health Check**: If partial close, validates new debt ratio against `miscData`.
    -   **Return Position**: Transfers NFT back to user.

3.  **Flash Loan Repayment Preparation**:
    -   After `operate`, the Router has received the withdrawn collateral.
    -   The `MorphoFlashLoanCallbackFacet` (outer wrapper) will approve Morpho to pull `borrowAmount` of collateral.
    -   *Invariant*: The amount withdrawn from the position MUST be greater than or equal to `borrowAmount` (plus any swap slippage loss on the way out, though flash loan repayment is in collateral token so no slippage there). actually, the user must withdraw enough collateral to cover the flash loan principal.

### 7.3 Sequence Diagram (Close)

```mermaid
sequenceDiagram
    participant User
    participant Router
    participant Morpho
    participant PoolManager
    participant Pool
    participant SwapTarget

    User->>Router: closeOrRemovePositionFlashLoanV2(...)
    Router->>Morpho: flashLoan(collateral, borrowAmount)
    
    activate Morpho
    Morpho->>Router: onMorphoFlashLoan()
    activate Router
    
    Router->>SwapTarget: Swap(Collateral -> fxUSD)
    Router->>PoolManager: operate(Repay Debt, Withdraw Collateral)
    PoolManager->>Pool: Burn fxUSD, Send Collateral to Router
    Router->>Router: Check Debt Ratio (if partial)
    
    Router-->>Morpho: Approve Repayment
    deactivate Router
    
    Morpho->>Morpho: Pull Collateral (Repay Loan)
    deactivate Morpho
    
    Router->>User: Convert remaining Collateral -> Target Token
```

## 8. Error Handling

| Error | Description |
| --- | --- |
| `ErrorInsufficientAmountSwapped` | Thrown if the swap output is less than `minOut`. |
| `ErrorDebtRatioOutOfRange` | Thrown if the position's debt ratio is outside the specified `miscData` range after operation. |
| `ErrorNotFromMorpho` | Thrown if the flash loan callback caller is not Morpho. |
| `ErrorNotFromRouterFlashLoan` | Thrown if the callback is triggered outside of a Router-initiated flash loan context. |
| `ErrorTopLevelCall` | Thrown if the entry point is called by a contract that is not a whitelisted smart wallet. |

## 9. Configuration & Constants

- **Morpho Address**: Immutable, set at deployment.
- **PoolManager**: Immutable.
- **fxUSD**: Immutable.
- **Whitelist**: Smart wallet whitelist address.
