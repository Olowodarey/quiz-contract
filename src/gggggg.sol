// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title QuizApp
 * @dev A decentralized quiz platform with IPFS content storage and NFT rewards
 */
contract QuizApp is ERC721, AccessControl, Pausable, ReentrancyGuard {
    bytes32 public constant QUIZ_CREATOR_ROLE = keccak256("QUIZ_CREATOR_ROLE");
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");

    struct Quiz {
        string cid; // IPFS content identifier
        bytes32 answersHash; // keccak256(abi.encode(quizId, correctAnswersArray))
        uint8 numQuestions; // Number of questions in the quiz
        uint256 startsAt; // Quiz start timestamp
        uint256 endsAt; // Quiz end timestamp
        uint8 rewardThreshold; // Minimum score to earn reward (out of numQuestions)
        string rewardTokenURI; // Metadata URI for the reward NFT
        address creator; // Quiz creator address
        bool isFinalized; // Whether correct answers have been revealed
        uint8[] revealedAnswers; // Correct answers (revealed after finalization)
        uint256 totalParticipants; // Number of registered participants
    }

    struct PlayerSubmission {
        uint8[] answers; // Player's submitted answers
        uint256 submittedAt; // Submission timestamp
        bool hasSubmitted; // Whether player has submitted answers
        bool hasSettled; // Whether score has been settled
        uint8 score; // Player's final score
        bool hasClaimedReward; // Whether player has claimed NFT reward
    }

    // State variables
    mapping(uint256 => Quiz) public quizzes;
    mapping(uint256 => mapping(address => PlayerSubmission))
        public playerSubmissions;
    mapping(uint256 => mapping(address => bool)) public registeredPlayers;

    uint256 public nextQuizId = 1;
    uint256 public nextTokenId = 1;

    // Events
    event QuizCreated(
        uint256 indexed quizId,
        address indexed creator,
        string cid,
        uint256 startsAt,
        uint256 endsAt
    );

    event PlayerRegistered(uint256 indexed quizId, address indexed player);

    event AnswersSubmitted(
        uint256 indexed quizId,
        address indexed player,
        uint8[] answers,
        uint256 submittedAt
    );

    event QuizFinalized(uint256 indexed quizId, uint8[] correctAnswers);

    event ScoreSettled(
        uint256 indexed quizId,
        address indexed player,
        uint8 score
    );

    event RewardClaimed(
        uint256 indexed quizId,
        address indexed player,
        uint256 tokenId
    );

    constructor(
        address defaultAdmin,
        address pauser
    ) ERC721("QuizApp Rewards", "QUIZ") {
        _grantRole(DEFAULT_ADMIN_ROLE, defaultAdmin);
        _grantRole(PAUSER_ROLE, pauser);
        _grantRole(QUIZ_CREATOR_ROLE, defaultAdmin);
    }

    /**
     * @dev Create a new quiz
     * @param cid IPFS content identifier for quiz data
     * @param answersHash Hash of correct answers
     * @param numQuestions Number of questions in the quiz
     * @param startsAt Quiz start timestamp
     * @param endsAt Quiz end timestamp
     * @param rewardThreshold Minimum score to earn reward
     * @param rewardTokenURI Metadata URI for reward NFT
     */
    function createQuiz(
        string calldata cid,
        bytes32 answersHash,
        uint8 numQuestions,
        uint256 startsAt,
        uint256 endsAt,
        uint8 rewardThreshold,
        string calldata rewardTokenURI
    ) external onlyRole(QUIZ_CREATOR_ROLE) whenNotPaused returns (uint256) {
        require(bytes(cid).length > 0, "CID cannot be empty");
        require(answersHash != bytes32(0), "Answers hash cannot be empty");
        require(numQuestions > 0, "Must have at least one question");
        require(startsAt > block.timestamp, "Start time must be in the future");
        require(endsAt > startsAt, "End time must be after start time");
        require(
            rewardThreshold <= numQuestions,
            "Threshold cannot exceed question count"
        );

        uint256 quizId = nextQuizId++;

        quizzes[quizId] = Quiz({
            cid: cid,
            answersHash: answersHash,
            numQuestions: numQuestions,
            startsAt: startsAt,
            endsAt: endsAt,
            rewardThreshold: rewardThreshold,
            rewardTokenURI: rewardTokenURI,
            creator: msg.sender,
            isFinalized: false,
            revealedAnswers: new uint8[](0),
            totalParticipants: 0
        });

        emit QuizCreated(quizId, msg.sender, cid, startsAt, endsAt);
        return quizId;
    }

    /**
     * @dev Register for a quiz
     * @param quizId The quiz to register for
     */
    function register(uint256 quizId) external whenNotPaused {
        Quiz storage quiz = quizzes[quizId];
        require(quiz.creator != address(0), "Quiz does not exist");
        require(
            block.timestamp < quiz.startsAt,
            "Registration period has ended"
        );
        require(!registeredPlayers[quizId][msg.sender], "Already registered");

        registeredPlayers[quizId][msg.sender] = true;
        quiz.totalParticipants++;

        emit PlayerRegistered(quizId, msg.sender);
    }

    /**
     * @dev Submit answers for a quiz (batch submission)
     * @param quizId The quiz to submit answers for
     * @param answers Array of answer indices
     */
    function submitAnswersBatch(
        uint256 quizId,
        uint8[] calldata answers
    ) external whenNotPaused nonReentrant {
        Quiz storage quiz = quizzes[quizId];
        require(quiz.creator != address(0), "Quiz does not exist");
        require(
            registeredPlayers[quizId][msg.sender],
            "Not registered for this quiz"
        );
        require(
            block.timestamp >= quiz.startsAt && block.timestamp <= quiz.endsAt,
            "Quiz is not active"
        );
        require(
            answers.length == quiz.numQuestions,
            "Invalid number of answers"
        );
        require(
            !playerSubmissions[quizId][msg.sender].hasSubmitted,
            "Already submitted"
        );

        playerSubmissions[quizId][msg.sender] = PlayerSubmission({
            answers: answers,
            submittedAt: block.timestamp,
            hasSubmitted: true,
            hasSettled: false,
            score: 0,
            hasClaimedReward: false
        });

        emit AnswersSubmitted(quizId, msg.sender, answers, block.timestamp);
    }

    /**
     * @dev Finalize quiz by revealing correct answers
     * @param quizId The quiz to finalize
     * @param correctAnswers Array of correct answer indices
     */
    function finalize(
        uint256 quizId,
        uint8[] calldata correctAnswers
    ) external whenNotPaused {
        Quiz storage quiz = quizzes[quizId];
        require(quiz.creator != address(0), "Quiz does not exist");
        require(
            msg.sender == quiz.creator ||
                hasRole(DEFAULT_ADMIN_ROLE, msg.sender),
            "Only creator or admin can finalize"
        );
        require(block.timestamp >= quiz.endsAt, "Quiz has not ended yet");
        require(!quiz.isFinalized, "Quiz already finalized");
        require(
            correctAnswers.length == quiz.numQuestions,
            "Invalid number of answers"
        );

        // Verify answers hash
        bytes32 computedHash = keccak256(abi.encode(quizId, correctAnswers));
        require(computedHash == quiz.answersHash, "Answers hash mismatch");

        quiz.isFinalized = true;
        quiz.revealedAnswers = correctAnswers;

        emit QuizFinalized(quizId, correctAnswers);
    }

    /**
     * @dev Settle player's score after quiz finalization
     * @param quizId The quiz to settle score for
     */
    function settleScore(uint256 quizId) external whenNotPaused {
        Quiz storage quiz = quizzes[quizId];
        PlayerSubmission storage submission = playerSubmissions[quizId][
            msg.sender
        ];

        require(quiz.creator != address(0), "Quiz does not exist");
        require(quiz.isFinalized, "Quiz not finalized yet");
        require(submission.hasSubmitted, "No submission found");
        require(!submission.hasSettled, "Score already settled");

        uint8 score = 0;
        for (uint8 i = 0; i < quiz.numQuestions; i++) {
            if (submission.answers[i] == quiz.revealedAnswers[i]) {
                score++;
            }
        }

        submission.score = score;
        submission.hasSettled = true;

        emit ScoreSettled(quizId, msg.sender, score);
    }

    /**
     * @dev Claim NFT reward if eligible
     * @param quizId The quiz to claim reward for
     */
    function claimReward(uint256 quizId) external whenNotPaused nonReentrant {
        Quiz storage quiz = quizzes[quizId];
        PlayerSubmission storage submission = playerSubmissions[quizId][
            msg.sender
        ];

        require(quiz.creator != address(0), "Quiz does not exist");
        require(submission.hasSettled, "Score not settled yet");
        require(
            submission.score >= quiz.rewardThreshold,
            "Score below threshold"
        );
        require(!submission.hasClaimedReward, "Reward already claimed");

        submission.hasClaimedReward = true;
        uint256 tokenId = nextTokenId++;

        _safeMint(msg.sender, tokenId);
        _setTokenURI(tokenId, quiz.rewardTokenURI);

        emit RewardClaimed(quizId, msg.sender, tokenId);
    }

    /**
     * @dev Get quiz information
     * @param quizId The quiz ID
     */
    function getQuiz(uint256 quizId) external view returns (Quiz memory) {
        require(quizzes[quizId].creator != address(0), "Quiz does not exist");
        return quizzes[quizId];
    }

    /**
     * @dev Get player submission for a quiz
     * @param quizId The quiz ID
     * @param player The player address
     */
    function getPlayerSubmission(
        uint256 quizId,
        address player
    ) external view returns (PlayerSubmission memory) {
        return playerSubmissions[quizId][player];
    }

    /**
     * @dev Check if player is registered for a quiz
     * @param quizId The quiz ID
     * @param player The player address
     */
    function isPlayerRegistered(
        uint256 quizId,
        address player
    ) external view returns (bool) {
        return registeredPlayers[quizId][player];
    }

    /**
     * @dev Get current quiz count
     */
    function getCurrentQuizId() external view returns (uint256) {
        return nextQuizId - 1;
    }

    // Admin functions
    function pause() public onlyRole(PAUSER_ROLE) {
        _pause();
    }

    function unpause() public onlyRole(PAUSER_ROLE) {
        _unpause();
    }

    function grantQuizCreatorRole(
        address account
    ) public onlyRole(DEFAULT_ADMIN_ROLE) {
        _grantRole(QUIZ_CREATOR_ROLE, account);
    }

    // Required overrides
    function supportsInterface(
        bytes4 interfaceId
    ) public view override(ERC721, AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }

    // Internal function to set token URI (simplified for this example)
    mapping(uint256 => string) private _tokenURIs;

    function _setTokenURI(uint256 tokenId, string memory _tokenURI) internal {
        _tokenURIs[tokenId] = _tokenURI;
    }

    function tokenURI(
        uint256 tokenId
    ) public view override returns (string memory) {
        require(_ownerOf(tokenId) != address(0), "Token does not exist");
        return _tokenURIs[tokenId];
    }
}
