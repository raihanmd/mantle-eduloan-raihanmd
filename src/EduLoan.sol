// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

/// @title EduLoan - Decentralized Student Loan System
/// @author raihanmd
/// @notice Sistem pinjaman pendidikan terdesentralisasi di Mantle Network
/// @dev Challenge Final Mantle Co-Learning Camp
contract EduLoan {
    // ============================================
    // ERRORS
    // ============================================
    error EduLoan__TransferFailed();
    error EduLoan__OnlyOwner();
    error EduLoan__OnlyBorrower();
    error EduLoan__LoanDoesNotExist();
    error EduLoan__LoanAmountNotInRange(uint256 submitted, uint256 min, uint256 max);
    error EduLoan__LoanNotPending();
    error EduLoan__LoanNotApproved();
    error EduLoan__InsufficientContractBalance();
    error EduLoan__RefundFailed();
    error EduLoan__LoanNotActive();
    error EduLoan__InvalidPaymentAmount();
    error EduLoan__DeadlineNotPassed();

    // ============================================
    // ENUMS & STRUCTS
    // ============================================

    enum LoanStatus {
        Pending,
        Approved,
        Active,
        Repaid,
        Defaulted,
        Rejected
    }

    struct Loan {
        uint256 loanId;
        uint256 principalAmount;
        uint256 totalAmount;
        uint256 amountRepaid;

        address borrower;
        uint40 applicationTime;
        uint40 approvalTime;
        uint16 interestRate;

        uint40 deadline;
        LoanStatus status;

        string purpose;
    }

    // ============================================
    // STATE VARIABLES
    // ============================================

    uint16 private constant INTEREST_RATE = 500; // 5% dalam basis points
    uint16 private constant INTEREST_BASIS_POINTS = 10000;
    uint40 private constant LOAN_DURATION = 365 days;
    uint256 private constant MIN_LOAN = 0.01 ether;
    uint256 private constant MAX_LOAN = 10 ether;

    address immutable i_admin;
    uint256 private s_loanCounter;

    mapping(uint256 => Loan) private s_loans;
    mapping(address => uint256[]) private s_borrowerLoans;

    // ============================================
    // EVENTS
    // ============================================

    event LoanApplied(uint256 indexed loanId, address indexed borrower, uint256 amount, string purpose);
    event LoanApproved(uint256 indexed loanId, address indexed borrower, uint256 totalAmount);
    event LoanRejected(uint256 indexed loanId, address indexed borrower, string reason);
    event LoanDisbursed(uint256 indexed loanId, address indexed borrower, uint256 amount);
    event PaymentMade(uint256 indexed loanId, address indexed borrower, uint256 amount, uint256 remaining);
    event LoanRepaid(uint256 indexed loanId, address indexed borrower);
    event LoanDefaulted(uint256 indexed loanId, address indexed borrower);

    // ============================================
    // MODIFIERS
    // ============================================

    modifier onlyAdmin() {
        if (msg.sender != i_admin) revert EduLoan__OnlyOwner();
        _;
    }

    modifier onlyBorrower(uint256 _loanId) {
        if (msg.sender != s_loans[_loanId].borrower) revert EduLoan__OnlyBorrower();
        _;
    }

    modifier loanExists(uint256 _loanId) {
        if (_loanId == 0 || _loanId > s_loanCounter) {
            revert EduLoan__LoanDoesNotExist();
        }
        _;
    }

    // ============================================
    // CONSTRUCTOR
    // ============================================

    constructor() {
        i_admin = msg.sender;
    }

    // ============================================
    // MAIN FUNCTIONS
    // ============================================

    /// @notice Mahasiswa mengajukan pinjaman
    /// @param _amount Jumlah pinjaman yang diajukan
    /// @param _purpose Tujuan pinjaman
    function applyLoan(uint256 _amount, string calldata _purpose) external {
        if (_amount < MIN_LOAN || _amount > MAX_LOAN) {
            revert EduLoan__LoanAmountNotInRange(_amount, MIN_LOAN, MAX_LOAN);
        }

        uint256 newLoanId;

        unchecked {
            newLoanId = s_loanCounter + 1;
        }

        s_loanCounter = newLoanId;

        // 100
        // 100 * 500 = 50000
        // 50000 / 10000 = 5
        // 105
        uint256 totalAmount = _amount + ((_amount * INTEREST_RATE) / INTEREST_BASIS_POINTS);

        Loan memory newLoan = Loan({
            loanId: newLoanId,
            borrower: msg.sender,
            principalAmount: _amount,
            totalAmount: totalAmount,
            amountRepaid: 0,
            interestRate: uint16(INTEREST_RATE),
            applicationTime: uint40(block.timestamp),
            approvalTime: 0,
            deadline: 0,
            status: LoanStatus.Pending,
            purpose: _purpose
        });

        s_loans[newLoanId] = newLoan;

        s_borrowerLoans[msg.sender].push(newLoanId);

        emit LoanApplied(newLoanId, msg.sender, _amount, _purpose);
    }

    /// @notice Admin menyetujui pinjaman
    /// @param _loanId ID pinjaman yang disetujui
    function approveLoan(uint256 _loanId) external loanExists(_loanId) onlyAdmin {
        Loan storage loan = s_loans[_loanId];

        if (loan.status != LoanStatus.Pending) {
            revert EduLoan__LoanNotPending();
        }

        loan.status = LoanStatus.Approved;
        loan.approvalTime = uint40(block.timestamp);

        emit LoanApproved(_loanId, loan.borrower, loan.totalAmount);
    }

    /// @notice Admin menolak pinjaman
    /// @param _loanId ID pinjaman yang ditolak
    /// @param _reason Alasan penolakan (Disimpan di Event saja biar hemat storage)
    function rejectLoan(uint256 _loanId, string calldata _reason) external loanExists(_loanId) onlyAdmin {
        Loan storage loan = s_loans[_loanId];

        if (loan.status != LoanStatus.Pending) {
            revert EduLoan__LoanNotPending();
        }

        loan.status = LoanStatus.Rejected;

        emit LoanRejected(_loanId, loan.borrower, _reason);
    }

    /// @notice Admin mencairkan dana pinjaman
    /// @param _loanId ID pinjaman yang dicairkan
    function disburseLoan(uint256 _loanId) external loanExists(_loanId) onlyAdmin {
        Loan storage loan = s_loans[_loanId];

        if (loan.status != LoanStatus.Approved) {
            revert EduLoan__LoanNotApproved();
        }

        uint256 amountToSend = loan.principalAmount;
        if (address(this).balance < amountToSend) {
            revert EduLoan__InsufficientContractBalance();
        }

        loan.status = LoanStatus.Active;
        loan.deadline = uint40(block.timestamp + LOAN_DURATION);

        (bool success,) = payable(loan.borrower).call{value: amountToSend}("");
        if (!success) {
            revert EduLoan__TransferFailed();
        }

        emit LoanDisbursed(_loanId, loan.borrower, amountToSend);
    }

    /// @notice Borrower membayar cicilan
    /// @param _loanId ID pinjaman
    function makePayment(uint256 _loanId) external payable loanExists(_loanId) onlyBorrower(_loanId) {
        Loan storage loan = s_loans[_loanId];

        if (loan.status != LoanStatus.Active) {
            revert EduLoan__LoanNotActive();
        }

        if (msg.value == 0) {
            revert EduLoan__InvalidPaymentAmount();
        }

        uint256 remainingDebt = loan.totalAmount - loan.amountRepaid;

        uint256 paymentAccepted = msg.value;
        uint256 refundAmount = 0;

        if (msg.value >= remainingDebt) {
            paymentAccepted = remainingDebt;
            refundAmount = msg.value - remainingDebt;

            loan.amountRepaid = loan.totalAmount;
            loan.status = LoanStatus.Repaid;

            emit LoanRepaid(_loanId, msg.sender);
        } else {
            loan.amountRepaid += msg.value;
        }

        if (refundAmount > 0) {
            (bool success,) = payable(msg.sender).call{value: refundAmount}("");
            if (!success) {
                revert EduLoan__RefundFailed();
            }
        }

        emit PaymentMade(_loanId, msg.sender, paymentAccepted, remainingDebt - paymentAccepted);
    }

    /// @notice Cek apakah pinjaman sudah default
    /// @param _loanId ID pinjaman
    function checkDefault(uint256 _loanId) external loanExists(_loanId) {
        Loan storage loan = s_loans[_loanId];

        if (loan.status != LoanStatus.Active) {
            revert EduLoan__LoanNotActive();
        }

        if (block.timestamp <= loan.deadline) {
            revert EduLoan__DeadlineNotPassed();
        }

        loan.status = LoanStatus.Defaulted;

        emit LoanDefaulted(_loanId, loan.borrower);
    }

    // ============================================
    // VIEW FUNCTIONS
    // ============================================

    /// @notice Lihat detail pinjaman
    function getLoanDetails(uint256 _loanId) public view returns (Loan memory) {
        return s_loans[_loanId];
    }

    /// @notice Lihat semua pinjaman milik caller
    function getMyLoans() public view returns (uint256[] memory) {
        return s_borrowerLoans[msg.sender];
    }

    /// @notice Hitung bunga dari principal
    function calculateInterest(uint256 _principal) public pure returns (uint256) {
        return (_principal * INTEREST_RATE) / INTEREST_BASIS_POINTS;
    }

    /// @notice Lihat sisa yang harus dibayar
    function getRemainingAmount(uint256 _loanId) public view returns (uint256) {
        Loan memory loan = s_loans[_loanId];
        return loan.totalAmount - loan.amountRepaid;
    }

    /// @notice Lihat saldo contract
    function getContractBalance() public view returns (uint256) {
        return address(this).balance;
    }

    function getInterestRate() public pure returns (uint256) {
        return INTEREST_RATE;
    }

    function getInterestRateBasisPoints() public pure returns (uint256) {
        return INTEREST_BASIS_POINTS;
    }

    function getLoanDuration() public pure returns (uint256) {
        return LOAN_DURATION;
    }

    function getMinLoan() public pure returns (uint256) {
        return MIN_LOAN;
    }

    function getMaxLoan() public pure returns (uint256) {
        return MAX_LOAN;
    }

    function getAdmin() public view returns (address) {
        return i_admin;
    }

    function getNumberOfLoan() public view returns (uint256) {
        return s_loanCounter;
    }

    // ============================================
    // ADMIN FUNCTIONS
    // ============================================

    /// @notice Admin deposit dana ke contract
    //  PENTING: Tambahkan keyword 'payable' agar bisa terima ETH
    function depositFunds() external payable onlyAdmin {}

    /// @notice Admin withdraw dana dari contract
    function withdrawFunds(uint256 _amount) external onlyAdmin {
        if (address(this).balance < _amount) {
            revert EduLoan__InsufficientContractBalance();
        }

        (bool success,) = payable(msg.sender).call{value: _amount}("");

        if (!success) {
            revert EduLoan__TransferFailed();
        }
    }
}
